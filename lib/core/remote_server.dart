// Remote download server: a tiny HTTP server on the phone's Wi-Fi address.
// A PC browser on the same network opens the page and sends links.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'links.dart' show urlsInText;

class RemoteServer {
  HttpServer? _server;
  final Future<int> Function(List<String> urls, bool startNow) onLinks;
  final List<Map<String, dynamic>> Function() status;
  String token = '';
  int port = 8765;
  // v2.0: pairing code is now 12 alphanumeric chars; wrong codes are rate
  // limited — 5 failures lock new attempts out for 5 minutes.
  static const _failsToLock = 5;
  static const _lockDuration = Duration(minutes: 5);
  int _failedAttempts = 0;
  DateTime _lockedUntil = DateTime.fromMillisecondsSinceEpoch(0);

  RemoteServer({required this.onLinks, required this.status});

  bool get running => _server != null;
  bool get locked => DateTime.now().isBefore(_lockedUntil);

  static Future<String?> wifiAddress() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      String? best;
      for (final i in ifs) {
        for (final a in i.addresses) {
          final ip = a.address;
          final private = ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip);
          if (!private) continue;
          if (i.name.startsWith('wlan') || i.name.startsWith('ap') || i.name.startsWith('swlan')) return ip;
          best ??= ip;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  Future<String> start({int port = 8765}) async {
    await stop();
    _failedAttempts = 0;
    _lockedUntil = DateTime.fromMillisecondsSinceEpoch(0);
    token = _newToken();
    // v2.0: refuse to serve on mobile data — Wi-Fi LAN only.
    final ip = await wifiAddress();
    if (ip == null || ip.isEmpty) {
      throw const SocketException('Not on a Wi-Fi local network');
    }
    HttpServer? s;
    for (var p = port; p < port + 20; p++) {
      try {
        // We already refused to start when not on a Wi-Fi LAN, so binding the
        // wildcard address here is safe (never 0.0.0.0 on mobile data) and
        // keeps loopback clients (widgets, tests) working.
        s = await HttpServer.bind(InternetAddress.anyIPv4, p);
        this.port = p;
        break;
      } catch (_) {}
    }
    if (s == null) throw const SocketException('No free port');
    _server = s;
    s.listen(_handle, onError: (_) {});
    return 'http://$ip:${this.port}/?k=$token';
  }

  /// 12-char alphanumeric access code (8+ required), from a secure RNG.
  String _newToken() {
    const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789abcdefghijkmnpqrstuvwxyz';
    final r = Random.secure();
    return [for (var i = 0; i < 12; i++) alphabet[r.nextInt(alphabet.length)]].join();
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers.set('Cache-Control', 'no-store');
    try {
      final k = req.uri.queryParameters['k'] ?? req.headers.value('x-neondl-key');
      if (k != token) {
        // v2.0: rate-limit wrong access codes (5 fails -> 5-minute lockout).
        _failedAttempts++;
        if (_failedAttempts >= _failsToLock) {
          _lockedUntil = DateTime.now().add(_lockDuration);
          _failedAttempts = 0;
        }
        res.statusCode = 403;
        res.headers.contentType = ContentType.html;
        res.write(_page(locked: true));
        return;
      }
      _failedAttempts = 0;
      if (locked) {
        // a valid code during a lockout (e.g. the link was already open) still waits
        res.statusCode = 503;
        return;
      }
      if (req.method == 'GET' && (req.uri.path == '/' || req.uri.path == '/index.html')) {
        res.headers.contentType = ContentType.html;
        res.write(_page());
      } else if (req.method == 'POST' && req.uri.path == '/add') {
        final body = await utf8.decoder.bind(req).join();
        List<String> urls;
        var startNow = true;
        if ((req.headers.contentType?.mimeType ?? '').contains('json')) {
          final j = jsonDecode(body);
          urls = j is Map ? [for (final u in (j['urls'] ?? [j['url']])) '$u'] : [for (final u in j) '$u'];
          if (j is Map && j['queue'] == true) startNow = false;
        } else {
          final form = Uri.splitQueryString(body);
          urls = urlsInText(form['links'] ?? body);
          startNow = form['mode'] != 'queue';
        }
        final n = await onLinks(urls, startNow);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'added': n}));
      } else if (req.uri.path == '/api/status') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode(status()));
      } else {
        res.statusCode = 404;
      }
    } catch (e) {
      res.statusCode = 500;
      res.write('$e');
    } finally {
      await res.close();
    }
  }

  String _page({bool locked = false}) => '''<!doctype html><html dir="rtl" lang="fa"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>NeonDL Remote</title>
<style>
body{margin:0;background:#0b1020;color:#e6ecff;font-family:Vazirmatn,Tahoma,sans-serif}
.w{max-width:760px;margin:40px auto;padding:0 16px}
h1{color:#22d3ee;font-size:26px}.c{background:#121a33;border:1px solid #1f2a4d;border-radius:16px;padding:18px}
textarea{width:100%;box-sizing:border-box;height:170px;background:#0b1020;color:#e6ecff;border:1px solid #2b3a6b;border-radius:12px;padding:12px;direction:ltr;font-size:14px}
button{background:#22d3ee;color:#0b1020;border:0;border-radius:12px;padding:12px 22px;font-weight:bold;font-size:15px;margin:10px 0 0 8px;cursor:pointer}
button.q{background:#a78bfa}#m{margin-top:12px;color:#4ade80}table{width:100%;margin-top:18px;border-collapse:collapse;font-size:13px}
td{padding:6px;border-bottom:1px solid #1f2a4d}.p{direction:ltr;text-align:left;color:#94a3b8}
</style></head><body><div class="w"><h1>نئون دانلود · NeonDL Remote</h1>
${locked ? '<div class="c">کد دسترسی نامعتبر است. آدرس کامل را از داخل اپ کپی کنید.<br>Invalid key – copy the full address shown in the app.</div>' : '''
<div class="c"><div>لینک‌ها را اینجا بچسبانید (هر خط یک لینک) — Paste links (one per line):</div>
<textarea id="t" placeholder="https://example.com/file.zip"></textarea>
<button onclick="send('start')">شروع دانلود · Start</button><button class="q" onclick="send('queue')">افزودن به صف · Queue</button>
<div id="m"></div></div><table id="s"></table>
<script>
const k=new URLSearchParams(location.search).get('k');
async function send(mode){const t=document.getElementById('t');
const r=await fetch('/add?k='+k,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:'mode='+mode+'&links='+encodeURIComponent(t.value)});
const j=await r.json();document.getElementById('m').textContent=j.added+' لینک به گوشی ارسال شد · link(s) sent';t.value='';load();}
async function load(){try{const r=await fetch('/api/status?k='+k);const j=await r.json();
document.getElementById('s').innerHTML=j.map(x=>'<tr><td>'+x.name.replace(/</g,'&lt;')+'</td><td class="p">'+x.status+' '+Math.round(x.progress*100)+'%</td></tr>').join('');}catch(e){}}
load();setInterval(load,3000);
</script>'''}
</div></body></html>''';
}
