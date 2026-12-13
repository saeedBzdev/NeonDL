// HLS (.m3u8) parsing, AES-128 decryption and segment download + merge.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

import 'engine.dart' show DownloadError, probeUrl;
import 'models.dart';
import 'net.dart';

class HlsVariant {
  final Uri uri;
  final int bandwidth;
  final String? resolution;
  final String? audioGroup;
  final String? codecs;
  HlsVariant(this.uri, this.bandwidth, this.resolution, this.audioGroup, this.codecs);
  @override
  String toString() => 'Variant($bandwidth $resolution $uri)';
}

class HlsKey {
  final String method; // NONE | AES-128 | SAMPLE-AES
  final Uri? uri;
  final Uint8List? iv;
  HlsKey(this.method, this.uri, this.iv);
}

class HlsSegment {
  final Uri uri;
  final double duration;
  final int sequence;
  final HlsKey? key;
  final int? byteLength;
  final int? byteOffset;
  HlsSegment(this.uri, this.duration, this.sequence, this.key, this.byteLength, this.byteOffset);
}

class HlsPlaylist {
  final bool isMaster;
  final List<HlsVariant> variants;
  final Map<String, Uri> audioGroups; // GROUP-ID -> default rendition URI
  final List<HlsSegment> segments;
  final Uri? mapUri;
  final int? mapLength;
  final int? mapOffset;
  final bool endList;
  HlsPlaylist({
    required this.isMaster,
    this.variants = const [],
    this.audioGroups = const {},
    this.segments = const [],
    this.mapUri,
    this.mapLength,
    this.mapOffset,
    this.endList = false,
  });
  double get duration => segments.fold(0.0, (a, s) => a + s.duration);
  bool get isFmp4 => mapUri != null;
}

/// Parses `KEY=VALUE,KEY2="quoted,value"` attribute lists.
Map<String, String> parseAttributes(String s) {
  final out = <String, String>{};
  final re = RegExp(r'([A-Z0-9-]+)=("[^"]*"|[^,]*)');
  for (final m in re.allMatches(s)) {
    var v = m.group(2)!;
    if (v.startsWith('"') && v.endsWith('"') && v.length >= 2) v = v.substring(1, v.length - 1);
    out[m.group(1)!] = v;
  }
  return out;
}

Uint8List? parseHexIv(String? s) {
  if (s == null) return null;
  var h = s.trim();
  if (h.startsWith('0x') || h.startsWith('0X')) h = h.substring(2);
  h = h.padLeft(32, '0');
  if (h.length != 32) return null;
  final b = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    b[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return b;
}

/// Default IV = media sequence number as a 128-bit big-endian integer.
Uint8List ivForSequence(int seq) {
  final b = Uint8List(16);
  var v = seq;
  for (var i = 15; i >= 8 && v > 0; i--) {
    b[i] = v & 0xff;
    v >>= 8;
  }
  return b;
}

HlsPlaylist parsePlaylist(String text, Uri base) {
  final lines = const LineSplitter().convert(text).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty || !lines.first.startsWith('#EXTM3U')) {
    throw FormatException('Not an M3U8 playlist');
  }
  final variants = <HlsVariant>[];
  final audio = <String, Uri>{};
  final segs = <HlsSegment>[];
  Uri? mapUri;
  int? mapLen, mapOff;
  var endList = false;
  var seq = 0;
  HlsKey? key;
  double? pendingDur;
  Map<String, String>? pendingStream;
  int? brLen, brOff;
  int nextOffset = 0;
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('#EXT-X-STREAM-INF:')) {
      pendingStream = parseAttributes(l.substring(18));
    } else if (l.startsWith('#EXT-X-MEDIA:')) {
      final a = parseAttributes(l.substring(13));
      if (a['TYPE'] == 'AUDIO' && a['URI'] != null && a['GROUP-ID'] != null) {
        if (!audio.containsKey(a['GROUP-ID']!) || a['DEFAULT'] == 'YES') audio[a['GROUP-ID']!] = base.resolve(a['URI']!);
      }
    } else if (l.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      seq = int.tryParse(l.substring(22).trim()) ?? 0;
    } else if (l.startsWith('#EXT-X-KEY:')) {
      final a = parseAttributes(l.substring(11));
      final m = a['METHOD'] ?? 'NONE';
      key = m == 'NONE' ? null : HlsKey(m, a['URI'] == null ? null : base.resolve(a['URI']!), parseHexIv(a['IV']));
    } else if (l.startsWith('#EXT-X-MAP:')) {
      final a = parseAttributes(l.substring(11));
      if (a['URI'] != null) mapUri = base.resolve(a['URI']!);
      if (a['BYTERANGE'] != null) {
        final p = a['BYTERANGE']!.split('@');
        mapLen = int.tryParse(p[0]);
        mapOff = p.length > 1 ? int.tryParse(p[1]) : 0;
      }
    } else if (l.startsWith('#EXTINF:')) {
      final v = l.substring(8).split(',').first;
      pendingDur = double.tryParse(v.trim()) ?? 0;
    } else if (l.startsWith('#EXT-X-BYTERANGE:')) {
      final p = l.substring(17).split('@');
      brLen = int.tryParse(p[0]);
      brOff = p.length > 1 ? int.tryParse(p[1]) : nextOffset;
    } else if (l.startsWith('#EXT-X-ENDLIST')) {
      endList = true;
    } else if (!l.startsWith('#')) {
      final uri = base.resolve(l);
      if (pendingStream != null) {
        variants.add(HlsVariant(uri, int.tryParse(pendingStream['BANDWIDTH'] ?? '') ?? 0, pendingStream['RESOLUTION'],
            pendingStream['AUDIO'], pendingStream['CODECS']));
        pendingStream = null;
      } else {
        segs.add(HlsSegment(uri, pendingDur ?? 0, seq, key, brLen, brOff));
        if (brLen != null) nextOffset = (brOff ?? 0) + brLen;
        seq++;
        pendingDur = null;
        brLen = null;
        brOff = null;
      }
    }
  }
  return HlsPlaylist(
    isMaster: variants.isNotEmpty,
    variants: variants,
    audioGroups: audio,
    segments: segs,
    mapUri: mapUri,
    mapLength: mapLen,
    mapOffset: mapOff,
    endList: endList,
  );
}

/// Best variant = highest bandwidth, preferring ones with muxed audio
/// (no separate audio rendition) so the merged file has sound.
HlsVariant pickBestVariant(List<HlsVariant> v, Map<String, Uri> audioGroups) {
  final sorted = [...v]..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
  final muxed = sorted.where((x) => x.audioGroup == null || !audioGroups.containsKey(x.audioGroup)).toList();
  return muxed.isNotEmpty ? muxed.first : sorted.first;
}

/// Variants for the quality picker (v1.8.5): highest bandwidth first,
/// duplicates (same resolution + bandwidth) collapsed. The preselected
/// entry is [pickBestVariant], not necessarily the first row.
List<HlsVariant> sortedVariants(List<HlsVariant> v) {
  final sorted = [...v]..sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
  final seen = <String>{};
  return [for (final x in sorted) if (seen.add('${x.resolution}|${x.bandwidth}')) x];
}

/// True when this variant needs a separate audio rendition to have sound
/// (which NeonDL does not merge — the picker marks such rows).
bool variantNeedsSeparateAudio(HlsVariant v, Map<String, Uri> audioGroups) =>
    v.audioGroup != null && audioGroups.containsKey(v.audioGroup);

/// `1920x1080 · 5.0 Mbps`, or just the bitrate when no resolution is given.
String variantLabel(HlsVariant v) {
  final mbps = v.bandwidth > 0 ? '${(v.bandwidth / 1000000).toStringAsFixed(1)} Mbps' : '';
  final res = (v.resolution ?? '').trim();
  if (res.isNotEmpty && mbps.isNotEmpty) return '$res · $mbps';
  return res.isNotEmpty ? res : mbps;
}

/// Fetches a playlist for the quality picker. Returns the parsed playlist
/// (master with variants, or a plain media playlist); throws on network /
/// HTTP / parse errors so the caller can simply proceed without a picker.
/// Uses the same proxy/headers/cookies/UA the download itself would use.
Future<HlsPlaylist> fetchHlsPlaylist(
  String url, {
  ProxyConfig? proxy,
  Map<String, String> headers = const {},
  String cookies = '',
  String userAgent = '',
  String authUser = '',
  String authPass = '',
}) async {
  final uri = Uri.parse(url);
  final client = buildClient(proxy: proxy, userAgent: userAgent.isEmpty ? kDefaultUA : userAgent,
      timeout: const Duration(seconds: 12));
  try {
    final req = await client.getUrl(uri);
    applyHeaders(req, headers: withBasicAuth(headers, authUser, authPass), cookies: cookies, userAgent: userAgent);
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode >= 400) {
      await res.drain<void>().catchError((_) {});
      throw DownloadError('HTTP ${res.statusCode}', retryable: res.statusCode >= 500);
    }
    final bytes = await res
        .fold<BytesBuilder>(BytesBuilder(copy: false), (b, c) => b..add(c))
        .timeout(const Duration(seconds: 20));
    return parsePlaylist(utf8.decode(bytes.takeBytes(), allowMalformed: true), uri);
  } finally {
    client.close(force: true);
  }
}

Uint8List aes128Decrypt(Uint8List data, Uint8List key, Uint8List iv) {
  final cipher = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
    ..init(false, pc.PaddedBlockCipherParameters(pc.ParametersWithIV(pc.KeyParameter(key), iv), null));
  return cipher.process(data);
}

Uint8List aes128Encrypt(Uint8List data, Uint8List key, Uint8List iv) {
  final cipher = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
    ..init(true, pc.PaddedBlockCipherParameters(pc.ParametersWithIV(pc.KeyParameter(key), iv), null));
  return cipher.process(data);
}

/// Concatenates segment files in order into [out] (TS or fMP4 with init).
Future<int> mergeSegments(List<String> parts, String out, {String? initPath}) async {
  final sink = File(out).openWrite();
  var total = 0;
  try {
    if (initPath != null) {
      final b = await File(initPath).readAsBytes();
      sink.add(b);
      total += b.length;
    }
    for (final p in parts) {
      final f = File(p);
      total += await f.length();
      await sink.addStream(f.openRead());
    }
  } finally {
    await sink.close();
  }
  return total;
}

class HlsDownloader {
  final DownloadTask task;
  final ProxyConfig? proxy;
  final RateLimiter limiter;
  final SpeedMeter meter;
  final void Function() onProgress;
  final int maxRetries;
  bool _stopped = false;
  late HttpClient _client;
  final Map<String, Uint8List> _keys = {};
  bool separateAudio = false;

  HlsDownloader(this.task,
      {this.proxy, required this.limiter, required this.meter, required this.onProgress, this.maxRetries = 5});

  void stop() => _stopped = true;
  String get tmpDir => '${task.filePath}.hls';

  Future<Uint8List> _get(Uri uri, {int? len, int? off, void Function(int)? onBytes}) async {
    final req = await _client.getUrl(uri);
    applyHeaders(req, headers: withBasicAuth(task.headers, task.authUser, task.authPass), cookies: task.cookies, userAgent: task.userAgent);
    if (len != null) req.headers.set(HttpHeaders.rangeHeader, 'bytes=${off ?? 0}-${(off ?? 0) + len - 1}');
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode >= 400) {
      await res.drain<void>().catchError((_) {});
      throw DownloadError('HTTP ${res.statusCode} for ${uri.pathSegments.isEmpty ? uri : uri.pathSegments.last}',
          retryable: res.statusCode >= 500 || res.statusCode == 429);
    }
    final b = BytesBuilder(copy: false);
    await for (final c in res.timeout(const Duration(seconds: 30))) {
      if (_stopped) throw DownloadError('stopped');
      await limiter.acquire(c.length);
      b.add(c);
      meter.add(c.length);
      onBytes?.call(c.length);
    }
    return b.takeBytes();
  }

  Future<Uint8List> _retry(Future<Uint8List> Function() f) async {
    var n = 0;
    while (true) {
      try {
        return await f();
      } catch (e) {
        if (_stopped) rethrow;
        if (e is DownloadError && !e.retryable) rethrow;
        if (++n > maxRetries) rethrow;
        await Future.delayed(Duration(milliseconds: 400 * n * n));
      }
    }
  }

  Future<HlsPlaylist> resolveMedia() async {
    // v1.8.5: a quality the user picked at add time is stored on the task;
    // go straight to that variant playlist so start AND resume keep the
    // same quality. If it no longer parses as a media playlist (expired
    // signed URL etc.), fall back to resolving the master as before.
    final picked = task.hlsVariantUrl;
    if (picked != null && picked.isNotEmpty) {
      try {
        final uri = Uri.parse(picked);
        final pl = parsePlaylist(utf8.decode(await _retry(() => _get(uri)), allowMalformed: true), uri);
        if (!pl.isMaster && pl.segments.isNotEmpty) {
          separateAudio = task.hlsSeparateAudio;
          return pl;
        }
      } catch (_) {
        // fall through to the master playlist
      }
    }
    var uri = Uri.parse(task.url);
    var pl = parsePlaylist(utf8.decode(await _retry(() => _get(uri)), allowMalformed: true), uri);
    if (pl.isMaster) {
      final best = pickBestVariant(pl.variants, pl.audioGroups);
      separateAudio = best.audioGroup != null && pl.audioGroups.containsKey(best.audioGroup);
      uri = best.uri;
      pl = parsePlaylist(utf8.decode(await _retry(() => _get(uri)), allowMalformed: true), uri);
    }
    return pl;
  }

  Future<void> run() async {
    _client = buildClient(proxy: proxy, userAgent: task.userAgent.isEmpty ? kDefaultUA : task.userAgent);
    try {
      // Opportunistic HTTPS upgrade for the playlist URL (same rule as HTTP
      // downloads): try https first, keep http when https is unreachable.
      // Any failure is ignored — the playlist fetch below reports the error.
      if (task.url.startsWith('http://')) {
        try {
          final p = await probeUrl(task.url,
              proxy: proxy,
              headers: task.headers,
              cookies: task.cookies,
              userAgent: task.userAgent,
              authUser: task.authUser,
              authPass: task.authPass);
          final u = Uri.tryParse(p.finalUrl);
          if (u != null && u.scheme == 'https') task.url = p.finalUrl;
        } catch (_) {}
      }
      final pl = await resolveMedia();
      if (pl.segments.isEmpty) throw DownloadError('Playlist has no segments', retryable: false);
      if (pl.segments.any((s) => s.key != null && s.key!.method != 'AES-128')) {
        throw DownloadError('SAMPLE-AES/DRM streams are not supported', retryable: false);
      }
      // fMP4 streams become .mp4, TS streams .ts
      final lower = task.fileName.toLowerCase();
      final stem = lower.endsWith('.m3u8')
          ? task.fileName.substring(0, task.fileName.length - 5)
          : lower.endsWith('.ts') || lower.endsWith('.mp4')
              ? task.fileName.substring(0, task.fileName.lastIndexOf('.'))
              : task.fileName;
      task.fileName = '$stem${pl.isFmp4 ? '.mp4' : '.ts'}';
      final dir = Directory(tmpDir);
      await dir.create(recursive: true);
      task.hlsTotal = pl.segments.length;
      String? initPath;
      if (pl.mapUri != null) {
        initPath = '$tmpDir/init.mp4';
        if (!await File(initPath).exists()) {
          final b = await _retry(() => _get(pl.mapUri!, len: pl.mapLength, off: pl.mapOffset));
          await File('$initPath.tmp').writeAsBytes(b, flush: true);
          await File('$initPath.tmp').rename(initPath);
        }
      }
      // what is already on disk (resume)
      var doneBytes = 0;
      final todo = <int>[];
      for (var i = 0; i < pl.segments.length; i++) {
        final f = File(_segPath(i));
        if (await f.exists()) {
          doneBytes += await f.length();
        } else {
          todo.add(i);
        }
      }
      task.hlsDone = pl.segments.length - todo.length;
      task.downloadedBytes = doneBytes;
      onProgress();
      var next = 0;
      Object? fatal;
      Future<void> worker() async {
        while (!_stopped && fatal == null) {
          if (next >= todo.length) return;
          final i = todo[next++];
          try {
            await _downloadSegment(pl.segments[i], i);
            task.hlsDone++;
            // estimate total from average segment size
            final avg = task.downloadedBytes / task.hlsDone.clamp(1, 1 << 30);
            task.totalBytes = (avg * task.hlsTotal).round();
            onProgress();
          } catch (e) {
            if (!_stopped) fatal ??= e;
          }
        }
      }

      await Future.wait([for (var w = 0; w < task.threads.clamp(1, 16); w++) worker()]);
      if (fatal != null) throw fatal!;
      if (_stopped) return;
      task.status = TaskStatus.merging;
      onProgress();
      final out = task.filePath;
      final total = await mergeSegments([for (var i = 0; i < pl.segments.length; i++) _segPath(i)], '$out.merge',
          initPath: initPath);
      if (await File(out).exists()) await File(out).delete();
      await File('$out.merge').rename(out);
      await dir.delete(recursive: true);
      task.totalBytes = total;
      task.downloadedBytes = total;
      if (!pl.endList) task.error = 'Live stream: saved the segments available at download time';
      if (separateAudio) task.error = 'Stream uses a separate audio track; video saved without it';
    } finally {
      _client.close(force: true);
    }
  }

  String _segPath(int i) => '$tmpDir/${i.toString().padLeft(6, '0')}.seg';

  Future<void> _downloadSegment(HlsSegment s, int i) async {
    var got = 0;
    void count(int n) {
      got += n;
      task.downloadedBytes += n;
    }

    try {
      var data = await _retry(() {
        task.downloadedBytes -= got; // a retry starts this segment over
        got = 0;
        return _get(s.uri, len: s.byteLength, off: s.byteOffset, onBytes: count);
      });
      if (s.key != null && s.key!.method == 'AES-128' && s.key!.uri != null) {
        final k = s.key!.uri.toString();
        _keys[k] ??= await _retry(() => _get(s.key!.uri!));
        final key = _keys[k]!;
        if (key.length != 16) throw DownloadError('Bad AES key length ${key.length}', retryable: false);
        data = aes128Decrypt(data, key, s.key!.iv ?? ivForSequence(s.sequence));
      }
      final p = _segPath(i);
      // count the decrypted (on-disk) size
      task.downloadedBytes += data.length - got;
      got = data.length;
      await File('$p.tmp').writeAsBytes(data, flush: true);
      await File('$p.tmp').rename(p);
    } catch (e) {
      task.downloadedBytes -= got;
      rethrow;
    }
  }
}
