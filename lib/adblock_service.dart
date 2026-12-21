// v1.9 — ad block list for the built-in browser: bundled asset, optional
// downloaded update (saved in the app's data folder), plus the extra web ad
// networks from core/adblock.dart. The list is pushed once to the native
// WebView filter (AdBlockWeb.kt) and kept here for the Dart-side checks.
import 'dart:io';

import 'package:flutter/services.dart';

import 'core/adblock.dart';
import 'core/net.dart';
import 'services.dart';

class AdBlockService {
  AdBlockService._();
  static final AdBlockService I = AdBlockService._();

  static const assetPath = 'assets/adblock/hosts.txt';

  Set<String> hosts = {};
  bool _loaded = false;
  Future<void>? _loading;

  /// When the downloaded list was saved, or null when the bundled one is used.
  DateTime? updatedAt;

  int get count => hosts.length;

  String _file(Services s) => '${s.dataDir}/adblock_hosts.txt';

  /// Loads the list once (downloaded copy if present, else the asset) and
  /// hands it to the native filter.
  Future<void> ensureLoaded(Services s) {
    if (_loaded) return Future.value();
    return _loading ??= _load(s);
  }

  Future<void> _load(Services s) async {
    String text = '';
    try {
      final f = File(_file(s));
      if (s.dataDir.isNotEmpty && await f.exists()) {
        text = await f.readAsString();
        updatedAt = await f.lastModified();
      }
    } catch (_) {}
    if (text.isEmpty) {
      try {
        text = await rootBundle.loadString(assetPath);
      } catch (_) {}
      updatedAt = null;
    }
    hosts = {...parseBlockList(text), ...kExtraAdHosts};
    _loaded = true;
    await s.adblockSetHosts(hosts.toList());
  }

  /// Downloads a fresh list ([kAdBlockUpdateUrl]) through the app's network
  /// settings (proxy / DoH). Returns the number of hosts, or throws.
  Future<int> update(Services s) async {
    final client = buildClient(proxy: s.manager.settings.proxy);
    try {
      final req = await client.getUrl(Uri.parse(kAdBlockUpdateUrl));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await res.drain<void>().catchError((_) {});
        throw HttpException('HTTP ${res.statusCode}');
      }
      final text = await readBodyText(res).timeout(const Duration(seconds: 60));
      final parsed = parseBlockList(text);
      // A captive portal / error page parses to (almost) nothing: keep the old list.
      if (parsed.length < 500) throw const FormatException('list too short');
      final f = File(_file(s));
      await f.parent.create(recursive: true);
      await f.writeAsString('${parsed.join('\n')}\n', flush: true);
      updatedAt = DateTime.now();
      hosts = {...parsed, ...kExtraAdHosts};
      _loaded = true;
      await s.adblockSetHosts(hosts.toList());
      return hosts.length;
    } finally {
      client.close(force: true);
    }
  }
}
