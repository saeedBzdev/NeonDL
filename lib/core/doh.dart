// DNS-over-HTTPS for downloads (v1.9).
//
// When enabled (Settings → Network → Secure DNS), direct HTTP(S) download
// connections resolve the server's host name with an RFC 8484 DoH resolver
// (Cloudflare, Google, AdGuard or a custom URL) instead of the system DNS.
// The TCP connection goes to the resolved IP, but TLS still uses the host
// name for SNI and certificate verification, and the HTTP Host header is
// unchanged (HttpClient builds it from the URL). Any DoH failure falls back to
// the system DNS, so a blocked resolver never breaks a download. A proxy, when
// set, bypasses DoH completely (the proxy resolves names itself).
//
// Pure Dart (dart:io), unit tested in test/v190_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Built-in resolvers (RFC 8484 wire format, GET `?dns=`).
const kDohProviders = <String, String>{
  'cloudflare': 'https://cloudflare-dns.com/dns-query',
  'google': 'https://dns.google/dns-query',
  'adguard': 'https://dns.adguard-dns.com/dns-query',
};

/// DNS record types used here.
const int kDnsA = 1;
const int kDnsCname = 5;
const int kDnsAAAA = 28;

/// Resolver URL for a settings [mode] (`off` | `cloudflare` | `google` |
/// `adguard` | `custom`), or null when DoH is off / the custom URL is not a
/// valid https URL.
String? dohEndpoint(String mode, String custom) {
  if (mode == 'off') return null;
  if (mode == 'custom') return validDohUrl(custom) ? custom.trim() : null;
  return kDohProviders[mode];
}

/// A custom resolver must be an absolute https URL with a host.
bool validDohUrl(String url) {
  final u = Uri.tryParse(url.trim());
  return u != null && u.scheme == 'https' && u.host.isNotEmpty;
}

/// Encodes a DNS query for [host] / [type] (RFC 1035 message, RD set).
/// RFC 8484 recommends ID 0 so responses are cache friendly.
Uint8List buildDnsQuery(String host, int type, {int id = 0}) {
  final b = BytesBuilder();
  b.add([id >> 8 & 0xff, id & 0xff, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]);
  final name = host.endsWith('.') ? host.substring(0, host.length - 1) : host;
  for (final label in name.split('.')) {
    final l = utf8.encode(label);
    if (l.isEmpty || l.length > 63) throw FormatException('bad DNS label in $host');
    b.addByte(l.length);
    b.add(l);
  }
  b.addByte(0);
  b.add([type >> 8 & 0xff, type & 0xff, 0, 1]);
  return b.takeBytes();
}

/// URL-safe base64 without padding (RFC 8484 `dns` parameter).
String base64UrlNoPad(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// One address from a DNS answer.
class DnsAnswer {
  final InternetAddress address;
  final int ttl;
  const DnsAnswer(this.address, this.ttl);
  @override
  String toString() => '${address.address} (ttl $ttl)';
}

int _skipName(Uint8List m, int off) {
  var o = off;
  for (var guard = 0; guard < 128; guard++) {
    if (o >= m.length) throw const FormatException('truncated DNS name');
    final len = m[o];
    if (len == 0) return o + 1;
    if (len & 0xC0 == 0xC0) return o + 2; // compression pointer ends the name
    if (len & 0xC0 != 0) throw const FormatException('bad DNS label');
    o += 1 + len;
  }
  throw const FormatException('DNS name too long');
}

/// Parses an RFC 1035 wire-format response and returns its A / AAAA answers
/// (CNAME records are skipped; resolvers put the final addresses in the same
/// answer section). Throws [FormatException] on a malformed message or a
/// non-zero response code (NXDOMAIN, SERVFAIL, …).
List<DnsAnswer> parseDnsResponse(Uint8List m) {
  if (m.length < 12) throw const FormatException('short DNS message');
  if (m[2] & 0x80 == 0) throw const FormatException('not a DNS response');
  final rcode = m[3] & 0x0f;
  if (rcode != 0) throw FormatException('DNS rcode $rcode');
  final qd = m[4] << 8 | m[5];
  final an = m[6] << 8 | m[7];
  var o = 12;
  for (var i = 0; i < qd; i++) {
    o = _skipName(m, o) + 4;
  }
  final out = <DnsAnswer>[];
  for (var i = 0; i < an; i++) {
    o = _skipName(m, o);
    if (o + 10 > m.length) throw const FormatException('truncated DNS record');
    final type = m[o] << 8 | m[o + 1];
    final ttl = (m[o + 4] << 24 | m[o + 5] << 16 | m[o + 6] << 8 | m[o + 7]) & 0x7fffffff;
    final rdlen = m[o + 8] << 8 | m[o + 9];
    o += 10;
    if (o + rdlen > m.length) throw const FormatException('truncated DNS rdata');
    if (type == kDnsA && rdlen == 4) {
      out.add(DnsAnswer(InternetAddress.fromRawAddress(Uint8List.fromList(m.sublist(o, o + 4))), ttl));
    } else if (type == kDnsAAAA && rdlen == 16) {
      out.add(DnsAnswer(InternetAddress.fromRawAddress(Uint8List.fromList(m.sublist(o, o + 16))), ttl));
    }
    o += rdlen;
  }
  return out;
}

/// Parses a JSON DoH answer (`application/dns-json`, Google / Cloudflare
/// style: `{"Status":0,"Answer":[{"type":1,"TTL":300,"data":"1.2.3.4"}]}`).
List<DnsAnswer> parseDnsJson(String body) {
  final j = jsonDecode(body);
  if (j is! Map) throw const FormatException('bad DoH JSON');
  final status = j['Status'];
  if (status is! int) throw const FormatException('bad DoH JSON status');
  if (status != 0) throw FormatException('DNS rcode $status');
  final out = <DnsAnswer>[];
  for (final a in (j['Answer'] as List? ?? const [])) {
    if (a is! Map) continue;
    final type = a['type'];
    if (type != kDnsA && type != kDnsAAAA) continue;
    final ip = InternetAddress.tryParse('${a['data']}'.trim());
    if (ip == null) continue;
    out.add(DnsAnswer(ip, (a['TTL'] as num?)?.toInt() ?? 60));
  }
  return out;
}

/// True for an IP literal (no lookup needed).
bool isIpLiteral(String host) => InternetAddress.tryParse(host.replaceAll('[', '').replaceAll(']', '')) != null;

/// DoH resolver with a small TTL cache. [endpoint] is an RFC 8484 URL; a
/// URL whose path ends in `/resolve` is queried with the JSON API instead.
class DohResolver {
  final String endpoint;
  final Duration timeout;
  final Map<String, (List<InternetAddress>, int)> _cache = {};

  /// Successful / failed lookups (diagnostics, tests).
  int hits = 0, failures = 0;

  DohResolver(this.endpoint, {this.timeout = const Duration(seconds: 4)});

  bool get _json => Uri.parse(endpoint).path.endsWith('/resolve');

  /// Addresses for [host] (IPv4 first, then IPv6), from cache when fresh.
  /// Throws when DoH fails or returns nothing; the caller falls back.
  Future<List<InternetAddress>> lookup(String host) async {
    final key = host.toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    final c = _cache[key];
    if (c != null && c.$2 > now) return c.$1;
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = ((_) => 'DIRECT');
    try {
      var ans = await _query(client, key, kDnsA);
      if (ans.isEmpty) ans = await _query(client, key, kDnsAAAA);
      if (ans.isEmpty) throw SocketException('DoH: no address for $host');
      final ttl = ans.map((a) => a.ttl).reduce((a, b) => a < b ? a : b).clamp(30, 3600);
      final addrs = [for (final a in ans) a.address];
      _cache[key] = (addrs, now + ttl * 1000);
      if (_cache.length > 256) _cache.remove(_cache.keys.first);
      hits++;
      return addrs;
    } catch (_) {
      failures++;
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<DnsAnswer>> _query(HttpClient client, String host, int type) async {
    final base = Uri.parse(endpoint);
    final Uri uri;
    if (_json) {
      uri = base.replace(queryParameters: {...base.queryParameters, 'name': host, 'type': type == kDnsA ? 'A' : 'AAAA'});
    } else {
      // Built by hand: Uri.replace would percent-encode nothing here, but keep
      // any query the custom URL already has.
      final q = 'dns=${base64UrlNoPad(buildDnsQuery(host, type))}';
      uri = Uri.parse(base.hasQuery ? '$endpoint&$q' : '$endpoint?$q');
    }
    final req = await client.getUrl(uri).timeout(timeout);
    req.headers.set(HttpHeaders.acceptHeader, _json ? 'application/dns-json' : 'application/dns-message');
    final res = await req.close().timeout(timeout);
    final body = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d)).timeout(timeout);
    if (res.statusCode != 200) throw SocketException('DoH HTTP ${res.statusCode}');
    final bytes = body.takeBytes();
    final ct = res.headers.contentType?.mimeType ?? '';
    if (_json || ct.contains('json')) return parseDnsJson(utf8.decode(bytes, allowMalformed: true));
    return parseDnsResponse(bytes);
  }
}

/// `HttpClient.connectionFactory` for direct connections that resolves
/// [uri]'s host with [resolver]. For https the socket is wrapped in TLS with
/// the original host name (SNI + certificate check). Falls back to the system
/// resolver when DoH fails or none of its addresses connects.
Future<ConnectionTask<Socket>> dohConnect(DohResolver resolver, Uri uri, {Duration connectTimeout = const Duration(seconds: 20)}) async {
  final host = uri.host;
  final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
  final secure = uri.scheme == 'https';
  var cancelled = false;
  Socket? current;

  Future<Socket> open() async {
    Socket? raw;
    if (!isIpLiteral(host)) {
      List<InternetAddress> addrs = const [];
      try {
        addrs = await resolver.lookup(host);
      } catch (_) {
        // DoH unreachable / blocked / NXDOMAIN: system DNS below.
      }
      for (final a in addrs) {
        if (cancelled) break;
        try {
          raw = await Socket.connect(a, port, timeout: connectTimeout);
          break;
        } catch (_) {}
      }
    }
    if (cancelled) {
      raw?.destroy();
      throw const SocketException('connection cancelled');
    }
    raw ??= await Socket.connect(host, port, timeout: connectTimeout);
    current = raw;
    if (!secure) return raw;
    // TLS over the connected socket, verified against the host name.
    final s = await SecureSocket.secure(raw, host: host);
    current = s;
    return s;
  }

  return ConnectionTask.fromSocket(open(), () {
    cancelled = true;
    current?.destroy();
  });
}
