// In-app update check (v1.8.5): asks the GitHub releases API for the latest
// NeonDL release and compares its tag with the running version. NeonDL is
// distributed outside Google Play, so without this users never learn that a
// new version exists. The Download button leads to the Neon Team Telegram
// channel (https://t.me/neonappsupdate), where the APK is posted — never to
// a direct APK link.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'net.dart';
import 'version.dart';

/// Where the update dialog's Download button sends the user.
const kUpdateChannelUrl = 'https://t.me/neonappsupdate';

/// Latest-release endpoint of the public repository.
const kLatestReleaseApi = 'https://api.github.com/repos/saeedBzdev/NeonDL/releases/latest';

/// Automatic checks run at most this often (manual checks ignore it).
const kUpdateCheckInterval = Duration(days: 1);

/// Parses a version tag like `v1.8.5`, `1.8.5+11` or `1.9` into numeric
/// parts. Returns null when there is no leading numeric version.
List<int>? parseVersion(String s) {
  var v = s.trim();
  if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
  // Drop build metadata / pre-release suffixes: 1.8.5+11, 1.9.0-beta.
  v = v.split('+').first.split('-').first.trim();
  if (v.isEmpty) return null;
  final parts = <int>[];
  for (final p in v.split('.')) {
    final n = int.tryParse(p.trim());
    if (n == null || n < 0) return null;
    parts.add(n);
  }
  return parts.isEmpty ? null : parts;
}

/// -1 / 0 / 1 comparing dotted versions; missing parts count as 0, so
/// `1.9` > `1.8.5` and `1.8` == `1.8.0`. Unparseable input compares as 0
/// (never claims an update it cannot prove).
int compareVersions(String a, String b) {
  final pa = parseVersion(a), pb = parseVersion(b);
  if (pa == null || pb == null) return 0;
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y ? -1 : 1;
  }
  return 0;
}

/// True when [latestTag] is a strictly newer version than [current].
bool isNewerVersion(String latestTag, String current) => compareVersions(latestTag, current) > 0;

/// Clean display form of a release tag (`v1.9.0` -> `1.9.0`).
String displayVersion(String tag) {
  final p = parseVersion(tag);
  return p == null ? tag.trim() : p.join('.');
}

class UpdateInfo {
  /// Tag as published, e.g. `v1.9.0`.
  final String tag;

  /// Release title / notes headline, when the API provides one.
  final String name;
  const UpdateInfo(this.tag, this.name);

  String get version => displayVersion(tag);
}

/// Extracts the update from a GitHub `releases/latest` JSON body. Returns
/// null for malformed bodies, drafts and pre-releases.
UpdateInfo? updateFromReleaseJson(Object? j) {
  if (j is! Map) return null;
  if (j['draft'] == true || j['prerelease'] == true) return null;
  final tag = j['tag_name'];
  if (tag is! String || parseVersion(tag) == null) return null;
  final name = j['name'];
  return UpdateInfo(tag, name is String ? name.trim() : '');
}

/// True when an automatic check is due (never checked, or the interval
/// passed). A clock set backwards also counts as due.
bool updateCheckDue(int lastCheckMs, DateTime now) {
  if (lastCheckMs <= 0) return true;
  final elapsed = now.millisecondsSinceEpoch - lastCheckMs;
  return elapsed < 0 || elapsed >= kUpdateCheckInterval.inMilliseconds;
}

/// Fetches the latest release. Throws on network/HTTP errors so the caller
/// can stay silent (automatic) or report (manual). Routes through the app's
/// proxy settings like every other request.
/// [api] overrides the endpoint (tests only).
Future<UpdateInfo?> fetchLatestRelease({ProxyConfig? proxy, String userAgent = kDefaultUA, Uri? api}) async {
  final client = buildClient(proxy: proxy, userAgent: userAgent.isEmpty ? kDefaultUA : userAgent, timeout: const Duration(seconds: 12));
  try {
    final req = await client.getUrl(api ?? Uri.parse(kLatestReleaseApi));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set('X-GitHub-Api-Version', '2022-11-28');
    // buildClient turns autoUncompress off (downloads need raw bytes) but
    // dart:io still sends `Accept-Encoding: gzip`, so GitHub answered with a
    // gzip body that utf8 decoding rejected (reported as a network error).
    // Ask for an uncompressed body, and still decode gzip if a server or
    // proxy ignores that.
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await readBodyText(res).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw HttpException('GitHub API HTTP ${res.statusCode}');
    return updateFromReleaseJson(jsonDecode(body));
  } finally {
    client.close(force: true);
  }
}

/// The version to compare against: the installed package version when the
/// platform reports one, else the compiled-in constant.
String currentVersionOf((String, int)? installed) =>
    (installed != null && parseVersion(installed.$1) != null) ? installed.$1 : kAppVersion;
