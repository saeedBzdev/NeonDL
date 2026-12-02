import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/archiver.dart';

void main() {
  late HttpServer s;
  final files = <String, (String, String)>{
    '/': ('text/html', '<html><head><link rel="stylesheet" href="/css/style.css"><script src="app.js"></script></head>'
        '<body><a href="/page2.html">Next</a> <a href="https://elsewhere.org/">Ext</a><img src="img/logo.png" srcset="img/logo.png 1x, img/logo2x.png 2x">'
        '<div style="background:url(img/bg.png)"></div></body></html>'),
    '/page2.html': ('text/html', '<html><body><a href="/">Home</a><img src="/img/logo.png"></body></html>'),
    '/css/style.css': ('text/css', '@import "base.css"; body{background:url("../img/bg.png")} @font-face{src:url(/fonts/f.woff2)}'),
    '/css/base.css': ('text/css', 'h1{color:red}'),
    '/app.js': ('application/javascript', 'console.log(1)'),
    '/img/logo.png': ('image/png', 'PNG1'),
    '/img/logo2x.png': ('image/png', 'PNG2'),
    '/img/bg.png': ('image/png', 'BG'),
    '/fonts/f.woff2': ('font/woff2', 'FONT'),
  };
  setUpAll(() async {
    s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) {
      final f = files[r.uri.path];
      if (f == null) {
        r.response.statusCode = 404;
      } else {
        r.response.headers.contentType = ContentType.parse(f.$1);
        r.response.write(f.$2);
      }
      r.response.close();
    });
  });
  tearDownAll(() => s.close(force: true));

  test('local path mapping', () {
    expect(localPathFor(Uri.parse('https://a.com/'), isPage: true), 'a.com/index.html');
    expect(localPathFor(Uri.parse('https://a.com/blog/post'), isPage: true), 'a.com/blog/post.html');
    expect(localPathFor(Uri.parse('https://a.com/x/y.css')), 'a.com/x/y.css');
    expect(localPathFor(Uri.parse('https://a.com/s.js?v=1')), startsWith('a.com/s_'));
    expect(relLink('a.com/blog/post.html', 'a.com/img/x.png'), '../img/x.png');
  });

  test('crawls same-site pages, saves assets, rewrites links for offline use', () async {
    final out = Directory.systemTemp.createTempSync('arch').path;
    final a = WebArchiver(Uri.parse('http://127.0.0.1:${s.port}/'), out, maxPages: 5);
    final start = await a.run();
    final host = '127.0.0.1';
    expect(start, '$host/index.html');
    final index = File('$out/$host/index.html').readAsStringSync();
    expect(index, contains('href="css/style.css"'));
    expect(index, contains('src="app.js"'));
    expect(index, contains('href="page2.html"'));
    expect(index, contains('https://elsewhere.org/'));
    expect(index, contains('img/logo2x.png 2x'));
    expect(index, contains("url('img/bg.png')"));
    final css = File('$out/$host/css/style.css').readAsStringSync();
    expect(css, contains("@import 'base.css'"));
    expect(css, contains("url('../img/bg.png')"));
    expect(css, contains("url('../fonts/f.woff2')"));
    for (final f in ['css/base.css', 'img/logo.png', 'img/logo2x.png', 'img/bg.png', 'fonts/f.woff2', 'page2.html', 'app.js']) {
      expect(File('$out/$host/$f').existsSync(), isTrue, reason: f);
    }
    expect(File('$out/$host/page2.html').readAsStringSync(), contains('href="index.html"'));
    expect(a.progress.pages, 2);
  });

  test('single page mode does not follow links', () async {
    final out = Directory.systemTemp.createTempSync('arch2').path;
    final a = WebArchiver(Uri.parse('http://127.0.0.1:${s.port}/'), out, maxPages: 1);
    await a.run();
    expect(File('$out/127.0.0.1/page2.html').existsSync(), isFalse);
    expect(File('$out/127.0.0.1/index.html').readAsStringSync(), contains('href="http://127.0.0.1:${s.port}/page2.html"'));
  });
}
