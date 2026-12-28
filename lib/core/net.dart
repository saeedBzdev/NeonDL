// HTTP client construction (HTTP / SOCKS5 proxy, UA, cookies, headers),
// a shared token-bucket speed limiter and a sliding-window speed meter.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'doh.dart';
import 'models.dart';

/// v1.9: DNS-over-HTTPS resolver used by direct (no proxy) download
/// connections, or null for the system DNS. Set by the download manager from
/// the settings (`configureDoh`).
DohResolver? dohResolver;

/// Applies the DoH settings: keeps the current resolver (and its cache) when
/// the endpoint did not change.
void configureDoh(String mode, String customUrl) {
  final ep = dohEndpoint(mode, customUrl);
  if (ep == null) {
    dohResolver = null;
  } else if (dohResolver?.endpoint != ep) {
    dohResolver = DohResolver(ep);
  }
}

/// Creates a dart:io HttpClient that routes through [proxy] (if enabled).
/// Without a proxy, host names are resolved with [dohResolver] when DoH is on
/// (TLS still verifies the original host name); a proxy bypasses DoH.
HttpClient buildClient({ProxyConfig? proxy, String userAgent = kDefaultUA, Duration timeout = const Duration(seconds: 20)}) {
  final c = HttpClient()
    ..connectionTimeout = timeout
    ..idleTimeout = const Duration(seconds: 15)
    ..autoUncompress = false
    ..userAgent = userAgent.trim().isEmpty ? kDefaultUA : userAgent.trim()
    ..maxConnectionsPerHost = 64;
  if (proxy != null && proxy.enabled) {
    if (proxy.type == ProxyType.http) {
      final cred = proxy.user.isNotEmpty ? '${proxy.user}:${proxy.pass}@' : '';
      c.findProxy = (_) => 'PROXY $cred${proxy.host}:${proxy.port}';
    } else {
      c.findProxy = (_) => 'DIRECT';
      c.connectionFactory = (uri, _, _) => socks5Connect(proxy, uri);
    }
  } else {
    c.findProxy = (_) => 'DIRECT';
    final doh = dohResolver;
    if (doh != null) c.connectionFactory = (uri, _, _) => dohConnect(doh, uri, connectTimeout: timeout);
  }
  return c;
}

/// v2.0: only cookies whose domain matches [host] are attached. A cookie
/// string captured in the browser belongs to one site; sending it to every
/// redirect target would leak it. A cookie attribute `Domain=.example.com`
/// (present in `k=v; Domain=...` forms) matches host and sub-domains.
String filterCookiesForHost(String cookies, String host) {
  if (cookies.trim().isEmpty || host.isEmpty) return cookies.trim();
  final h = host.toLowerCase();
  final out = <String>[];
  for (final pair in cookies.split(';')) {
    final p = pair.trim();
    if (p.isEmpty) continue;
    // look at the cookie's own Domain attribute, if any
    var domain = h;
    for (final attr in p.split(';').skip(1)) {
      final m = RegExp(r'^\s*domain\s*=\s*\.?([^;]+)\s*$', caseSensitive: false).firstMatch(attr);
      if (m != null) domain = m.group(1)!.trim().toLowerCase();
    }
    if (h == domain || h.endsWith('.$domain') || (domain.startsWith('.') && h.endsWith(domain))) {
      out.add(p.split(';').first.trim());
    }
  }
  return out.join('; ');
}

/// Applies per-download headers, cookies and UA to a request.
void applyHeaders(HttpClientRequest req, {Map<String, String> headers = const {}, String cookies = '', String userAgent = ''}) {
  req.followRedirects = true;
  req.maxRedirects = 10;
  if (userAgent.isNotEmpty) req.headers.set(HttpHeaders.userAgentHeader, userAgent);
  req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  headers.forEach((k, v) {
    if (k.trim().isEmpty) return;
    try {
      req.headers.set(k.trim(), v.trim());
    } catch (_) {}
  });
  // v2.0: only send cookies that belong to this request's host — never all
  // cookies to every (redirect) target.
  final scoped = filterCookiesForHost(cookies, req.uri.host);
  if (scoped.trim().isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, scoped.trim());
}

/// Reads a whole (small) text/JSON response body as UTF-8. Clients from
/// [buildClient] do not auto-uncompress, so a gzip body is decoded here.
Future<String> readBodyText(HttpClientResponse res) async {
  final bb = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, d) => b..add(d));
  var bytes = bb.takeBytes();
  final enc = (res.headers.value(HttpHeaders.contentEncodingHeader) ?? '').trim().toLowerCase();
  if (enc == 'gzip' || enc == 'x-gzip' || (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)) {
    try {
      bytes = Uint8List.fromList(gzip.decode(bytes));
    } catch (_) {}
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Parses "Key: value" lines into a header map.
Map<String, String> parseHeaderLines(String text) {
  final m = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final i = line.indexOf(':');
    if (i <= 0) continue;
    m[line.substring(0, i).trim()] = line.substring(i + 1).trim();
  }
  return m;
}

String headerLines(Map<String, String> h) => h.entries.map((e) => '${e.key}: ${e.value}').join('\n');

/// Splits `user:pass@` userinfo out of [uri] (percent-decoded). Returns the
/// URI without userinfo plus the credentials (empty when absent).
({Uri uri, String user, String pass}) splitAuth(Uri uri) {
  if (uri.userInfo.isEmpty) return (uri: uri, user: '', pass: '');
  final parts = uri.userInfo.split(':');
  final user = Uri.decodeComponent(parts[0]);
  final pass = parts.length > 1 ? Uri.decodeComponent(parts.sublist(1).join(':')) : '';
  return (uri: uri.replace(userInfo: ''), user: user, pass: pass);
}

/// Returns [headers] plus an `Authorization: Basic ...` entry when [user] is
/// non-empty. An explicit Authorization header set by the user wins.
Map<String, String> withBasicAuth(Map<String, String> headers, String user, String pass) {
  if (user.isEmpty) return headers;
  if (headers.keys.any((k) => k.toLowerCase() == 'authorization')) return headers;
  return {...headers, 'Authorization': 'Basic ${base64Encode(utf8.encode('$user:$pass'))}'};
}

// ---------------------------------------------------------------- SOCKS5

Future<ConnectionTask<Socket>> socks5Connect(ProxyConfig p, Uri target) async {
  final task = await Socket.startConnect(p.host, p.port);
  final fut = task.socket.then((s) => _socksHandshake(s, p, target));
  return ConnectionTask.fromSocket(fut, task.cancel);
}

Future<Socket> _socksHandshake(Socket s, ProxyConfig p, Uri target) async {
  final port = target.hasPort ? target.port : (target.scheme == 'https' ? 443 : 80);
  final buf = BytesBuilder();
  final waiters = <({int n, Completer<Uint8List> c})>[];
  void pump() {
    while (waiters.isNotEmpty && buf.length >= waiters.first.n) {
      final all = buf.takeBytes();
      final w = waiters.removeAt(0);
      w.c.complete(Uint8List.sublistView(all, 0, w.n));
      buf.add(Uint8List.sublistView(all, w.n));
    }
  }

  final done = Completer<void>();
  final sub = s.listen((d) {
    buf.add(d);
    pump();
  }, onError: (e) {
    for (final w in waiters) {
      if (!w.c.isCompleted) w.c.completeError(e);
    }
  }, onDone: () {
    for (final w in waiters) {
      if (!w.c.isCompleted) w.c.completeError(const SocketException('SOCKS5 proxy closed the connection'));
    }
    if (!done.isCompleted) done.complete();
  });
  Future<Uint8List> read(int n) {
    final c = Completer<Uint8List>();
    waiters.add((n: n, c: c));
    pump();
    return c.future.timeout(const Duration(seconds: 15));
  }

  try {
    final auth = p.user.isNotEmpty;
    s.add(auth ? [5, 2, 0, 2] : [5, 1, 0]);
    final g = await read(2);
    if (g[0] != 5) throw const SocketException('Not a SOCKS5 proxy');
    if (g[1] == 2) {
      final u = utf8.encode(p.user), pw = utf8.encode(p.pass);
      s.add([1, u.length, ...u, pw.length, ...pw]);
      final a = await read(2);
      if (a[1] != 0) throw const SocketException('SOCKS5 authentication failed');
    } else if (g[1] != 0) {
      throw const SocketException('SOCKS5: no acceptable auth method');
    }
    final host = utf8.encode(target.host);
    s.add([5, 1, 0, 3, host.length, ...host, port >> 8, port & 0xff]);
    final r = await read(4);
    if (r[1] != 0) throw SocketException('SOCKS5 connect failed (code ${r[1]})');
    final alen = switch (r[3]) { 1 => 4, 4 => 16, 3 => (await read(1))[0], _ => 0 };
    await read(alen + 2);
  } catch (e) {
    await sub.cancel();
    s.destroy();
    rethrow;
  }
  sub.pause();
  final leftover = buf.takeBytes();
  if (target.scheme == 'https') {
    // SecureSocket.secure takes over the raw socket subscription.
    return SecureSocket.secure(s, host: target.host);
  }
  return _ResumedSocket(s, sub, leftover);
}

/// Wraps a Socket whose stream was already listened to (for the SOCKS
/// handshake) so HttpClient can listen to it again.
class _ResumedSocket extends Stream<Uint8List> implements Socket {
  final Socket _s;
  final StreamController<Uint8List> _c = StreamController<Uint8List>();
  _ResumedSocket(this._s, StreamSubscription<Uint8List> sub, Uint8List leftover) {
    if (leftover.isNotEmpty) _c.add(leftover);
    sub.onData(_c.add);
    sub.onError(_c.addError);
    sub.onDone(_c.close);
    _c.onListen = sub.resume;
    _c.onPause = sub.pause;
    _c.onResume = sub.resume;
    _c.onCancel = () async {
      await sub.cancel();
    };
  }

  @override
  StreamSubscription<Uint8List> listen(void Function(Uint8List event)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      _c.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Encoding get encoding => _s.encoding;
  @override
  set encoding(Encoding e) => _s.encoding = e;
  @override
  void add(List<int> data) => _s.add(data);
  @override
  void addError(Object error, [StackTrace? st]) => _s.addError(error, st);
  @override
  Future addStream(Stream<List<int>> stream) => _s.addStream(stream);
  @override
  Future close() => _s.close();
  @override
  Future get done => _s.done;
  @override
  Future flush() => _s.flush();
  @override
  void write(Object? object) => _s.write(object);
  @override
  void writeAll(Iterable objects, [String separator = '']) => _s.writeAll(objects, separator);
  @override
  void writeCharCode(int charCode) => _s.writeCharCode(charCode);
  @override
  void writeln([Object? object = '']) => _s.writeln(object);
  @override
  InternetAddress get address => _s.address;
  @override
  int get port => _s.port;
  @override
  InternetAddress get remoteAddress => _s.remoteAddress;
  @override
  int get remotePort => _s.remotePort;
  @override
  void destroy() => _s.destroy();
  @override
  bool setOption(SocketOption option, bool enabled) => _s.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => _s.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => _s.setRawOption(option);
}

// ---------------------------------------------------------------- speed

/// Shared token bucket. [bytesPerSec] <= 0 means unlimited; can change live.
class RateLimiter {
  int bytesPerSec;
  double _tokens = 0;
  int _last = DateTime.now().microsecondsSinceEpoch;
  RateLimiter([this.bytesPerSec = 0]);

  Future<void> acquire(int n) async {
    while (bytesPerSec > 0) {
      final now = DateTime.now().microsecondsSinceEpoch;
      _tokens += (now - _last) / 1e6 * bytesPerSec;
      _last = now;
      // allow ~1/4 s burst
      final cap = bytesPerSec / 4 + n;
      if (_tokens > cap) _tokens = cap;
      if (_tokens >= n) {
        _tokens -= n;
        return;
      }
      final waitUs = ((n - _tokens) / bytesPerSec * 1e6).ceil().clamp(1000, 500000);
      await Future.delayed(Duration(microseconds: waitUs));
    }
  }
}

/// Sliding-window speed meter (bytes/second over the last ~3 s).
class SpeedMeter {
  final _samples = <(int, int)>[]; // (ms, bytes)
  int _peak = 0;
  void add(int bytes) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_samples.isNotEmpty && now - _samples.last.$1 < 250) {
      final l = _samples.removeLast();
      _samples.add((l.$1, l.$2 + bytes));
    } else {
      _samples.add((now, bytes));
    }
    _trim(now);
  }

  void _trim(int now) {
    while (_samples.isNotEmpty && now - _samples.first.$1 > 3000) {
      _samples.removeAt(0);
    }
  }

  int get bytesPerSec {
    final now = DateTime.now().millisecondsSinceEpoch;
    _trim(now);
    if (_samples.isEmpty) return 0;
    final span = (now - _samples.first.$1).clamp(1000, 3000);
    final total = _samples.fold<int>(0, (a, s) => a + s.$2);
    final v = total * 1000 ~/ span;
    if (v > _peak && span >= 1000) _peak = v;
    return v;
  }

  int get peak => _peak;
  void reset() => _samples.clear();
}
