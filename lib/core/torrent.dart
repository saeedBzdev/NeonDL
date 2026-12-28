// Torrent / magnet support on top of the (patched) pure-Dart dtorrent_task.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dtorrent_common/dtorrent_common.dart';
import 'package:dtorrent_parser/dtorrent_parser.dart';
import 'package:dtorrent_task/dtorrent_task.dart';
import 'package:dtorrent_tracker/dtorrent_tracker.dart';

import 'engine.dart' show DownloadError;
import 'models.dart';
import 'sanitize.dart';

class MagnetInfo {
  final String infoHash; // 40-char lowercase hex
  final String? name;
  final List<Uri> trackers;
  MagnetInfo(this.infoHash, this.name, this.trackers);

  /// v2.0: display / file name from the `dn=` param, sanitized (the magnet
  /// link is untrusted input and must never produce a path escape).
  String get safeName => sanitizePathName(name ?? infoHash);
}

const _b32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

String? _base32ToHex(String s) {
  var bits = 0, value = 0;
  final out = StringBuffer();
  for (final c in s.toUpperCase().split('')) {
    final i = _b32.indexOf(c);
    if (i < 0) return null;
    value = (value << 5) | i;
    bits += 5;
    if (bits >= 8) {
      out.write(((value >> (bits - 8)) & 0xff).toRadixString(16).padLeft(2, '0'));
      bits -= 8;
    }
  }
  return out.toString();
}

MagnetInfo? parseMagnet(String link) {
  if (!link.startsWith('magnet:?')) return null;
  final params = link.substring(8).split('&');
  String? hash, name;
  final tr = <Uri>[];
  for (final p in params) {
    final i = p.indexOf('=');
    if (i < 0) continue;
    final k = p.substring(0, i);
    var v = p.substring(i + 1);
    try {
      v = Uri.decodeQueryComponent(v);
    } catch (_) {}
    if (k == 'xt' && v.toLowerCase().startsWith('urn:btih:')) {
      final h = v.substring(9);
      if (h.length == 40) hash = h.toLowerCase();
      if (h.length == 32) hash = _base32ToHex(h);
    } else if (k == 'dn') {
      name = v;
    } else if (k == 'tr') {
      final u = Uri.tryParse(v);
      if (u != null) tr.add(u);
    }
  }
  if (hash == null || hash.length != 40) return null;
  return MagnetInfo(hash, name, tr);
}

Uint8List _bstr(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList([...utf8.encode('${b.length}:'), ...b]);
}

/// Wraps a raw bencoded `info` dict (from BEP 9 metadata exchange) into a
/// complete .torrent file.
Uint8List buildTorrentFile(Uint8List rawInfo, List<Uri> trackers) {
  final b = BytesBuilder();
  b.add(utf8.encode('d'));
  if (trackers.isNotEmpty) {
    b.add(_bstr('announce'));
    b.add(_bstr(trackers.first.toString()));
    b.add(_bstr('announce-list'));
    b.add(utf8.encode('l'));
    for (final t in trackers) {
      b.add(utf8.encode('l'));
      b.add(_bstr(t.toString()));
      b.add(utf8.encode('e'));
    }
    b.add(utf8.encode('e'));
  }
  b.add(_bstr('info'));
  b.add(rawInfo);
  b.add(utf8.encode('e'));
  return b.takeBytes();
}

/// Fetches torrent metadata for a magnet link via DHT + trackers (BEP 9).
Future<Uint8List> fetchMagnetMetadata(MagnetInfo m, {Duration timeout = const Duration(minutes: 3)}) async {
  final md = MetadataDownloader(m.infoHash);
  final listener = md.createListener();
  final tracker = TorrentAnnounceTracker(md);
  final tl = tracker.createListener();
  final done = Completer<Uint8List>();
  listener.on<MetaDataDownloadComplete>((e) {
    if (!done.isCompleted) done.complete(Uint8List.fromList(e.data));
  });
  tl.on<AnnouncePeerEventEvent>((event) {
    final peers = event.event?.peers;
    if (peers == null) return;
    for (final p in peers) {
      md.addNewPeerAddress(p, PeerSource.tracker);
    }
  });
  final hashBuf = Uint8List.fromList([for (var i = 0; i < 40; i += 2) int.parse(m.infoHash.substring(i, i + 2), radix: 16)]);
  md.startDownload();
  for (final t in m.trackers) {
    try {
      tracker.runTracker(t, hashBuf);
    } catch (_) {}
  }
  final sub = findPublicTrackers().listen((urls) {
    for (final u in urls) {
      try {
        tracker.runTracker(u, hashBuf);
      } catch (_) {}
    }
  });
  try {
    final raw = await done.future.timeout(timeout);
    return buildTorrentFile(raw, m.trackers);
  } on TimeoutException {
    throw DownloadError('Could not fetch magnet metadata (no peers found)', retryable: true);
  } finally {
    await sub.cancel();
    try {
      await tracker.stop(true);
    } catch (_) {}
    try {
      md.stop();
    } catch (_) {}
  }
}

/// Indices of pieces overlapping the selected files.
Set<int> wantedPieces(List<({int offset, int length})> files, List<int> selected, int pieceLength, int pieceCount) {
  final out = <int>{};
  for (final i in selected) {
    if (i < 0 || i >= files.length) continue;
    final f = files[i];
    if (f.length <= 0) continue;
    final a = f.offset ~/ pieceLength;
    final b = ((f.offset + f.length - 1) ~/ pieceLength).clamp(0, pieceCount - 1);
    for (var p = a; p <= b; p++) {
      out.add(p);
    }
  }
  return out;
}

Future<Torrent> parseTorrentFile(String path) => Torrent.parseFromFile(path);

class TorrentRunner {
  final DownloadTask task;
  final void Function() onProgress;
  final void Function(int bytes) onBytes;
  Torrent? _model;
  Timer? _timer;
  final _done = Completer<void>();
  bool _stopped = false;
  int _lastDownloaded = 0;
  int speed = 0;
  int peers = 0;

  TorrentRunner(this.task, {required this.onProgress, required this.onBytes});

  Future<void> run() async {
    final model = _model = await Torrent.parseFromFile(task.torrentFile!);
    // v2.0: torrent metadata is untrusted. Every file path in the torrent must
    // be a plain relative path with no traversal; refuse the task otherwise.
    for (final f in model.files) {
      if (!f.path.split(RegExp(r'[/\\]')).every((c) => c.isEmpty || (c != '.' && c != '..' && !c.startsWith('/')) ) ||
          f.path.startsWith('/') ||
          f.path.contains('..')) {
        throw DownloadError('Unsafe file path in torrent: ${f.path}', retryable: false);
      }
      final resolved = await safeJoinInDir(task.saveDir, f.path);
      if (resolved == null) {
        throw DownloadError('Unsafe file path in torrent: ${f.path}', retryable: false);
      }
    }
    final files = [for (final f in model.files) (offset: f.offset, length: f.length)];
    final all = task.torrentSelected.isEmpty || task.torrentSelected.length == files.length;
    final selected = all ? [for (var i = 0; i < files.length; i++) i] : task.torrentSelected;
    final wanted = wantedPieces(files, selected, model.pieceLength, model.pieces.length);
    task.totalBytes = selected.fold<int>(0, (a, i) => a + files[i].length);
    await Directory(task.saveDir).create(recursive: true);
    final t = TorrentTask.newTask(model, '${task.saveDir}${Platform.pathSeparator}', false, all ? null : WantedPieceSelector(wanted));
    final l = t.createListener();
    l.on<TaskCompleted>((_) {
      if (!_done.isCompleted) _done.complete();
    });
    await t.start();
    final m = task.magnet == null ? null : parseMagnet(task.magnet!);
    for (final u in {...model.announces, ...?m?.trackers}) {
      try {
        t.startAnnounceUrl(u, model.infoHashBuffer);
      } catch (_) {}
    }
    for (final n in model.nodes) {
      t.addDHTNode(n);
    }
    final pubSub = findPublicTrackers().listen((urls) {
      for (final u in urls) {
        try {
          t.startAnnounceUrl(u, model.infoHashBuffer);
        } catch (_) {}
      }
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final completed = t.stateFile?.bitfield.completedPieces.toSet() ?? <int>{};
      final have = completed.intersection(wanted);
      var bytes = 0;
      for (final p in have) {
        bytes += p == model.pieces.length - 1 ? model.length - p * model.pieceLength : model.pieceLength;
      }
      bytes = bytes.clamp(0, task.totalBytes);
      if (bytes > _lastDownloaded) onBytes(bytes - _lastDownloaded);
      _lastDownloaded = bytes;
      task.downloadedBytes = bytes;
      speed = (t.currentDownloadSpeed * 1000).round();
      peers = t.connectedPeersNumber;
      task.speed = speed;
      onProgress();
      if (wanted.isNotEmpty && have.length >= wanted.length && !_done.isCompleted) _done.complete();
    });
    try {
      await _done.future;
    } finally {
      _timer?.cancel();
      await pubSub.cancel();
      try {
        await t.stop();
      } catch (_) {}
    }
    if (_stopped) return;
    task.downloadedBytes = task.totalBytes;
    if (!all) {
      // remove partial files that were only touched by boundary pieces
      for (var i = 0; i < model.files.length; i++) {
        if (selected.contains(i)) continue;
        final p = await safeJoinInDir(task.saveDir, model.files[i].path);
        if (p == null) continue;
        final f = File(p);
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> stop() async {
    _stopped = true;
    if (!_done.isCompleted) _done.complete();
  }

  bool get stopped => _stopped;
  Torrent? get model => _model;
}
