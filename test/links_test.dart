import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/links.dart';

void main() {
  const html = '''<html><head><base href="https://site.com/files/"></head><body>
<a href="video/movie.mp4">Watch the movie</a>
<a href="/docs/manual.pdf?v=2#page3">Manual</a>
<a href="setup.exe">Installer</a>
<a href="https://mirror.net/archive.tar.gz">Mirror</a>
<a href="about.html">About</a>
<a href="#top">Top</a>
<a href="javascript:void(0)">JS</a>
<a href="magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=linux">Magnet</a>
<video poster="thumb.jpg"><source src="//cdn.site.com/hls/master.m3u8"></video>
<audio src="song.mp3"></audio>
<img src="a.png" srcset="b.webp 1x, c.webp 2x">
<a href="video/movie.mp4">duplicate</a>
<script>var player = {"file":"https:\\/\\/media.site.com\\/clip.webm"};</script>
</body></html>''';

  test('extracts downloadable links, resolves against <base>, de-duplicates', () {
    final l = extractLinks(html, 'https://site.com/page');
    final urls = l.map((e) => e.url).toList();
    expect(urls, contains('https://site.com/files/video/movie.mp4'));
    expect(urls, contains('https://site.com/docs/manual.pdf?v=2'));
    expect(urls, contains('https://site.com/files/setup.exe'));
    expect(urls, contains('https://mirror.net/archive.tar.gz'));
    expect(urls, contains('https://cdn.site.com/hls/master.m3u8'));
    expect(urls, contains('https://site.com/files/song.mp3'));
    expect(urls, contains('https://site.com/files/c.webp'));
    expect(urls, contains('https://media.site.com/clip.webm'));
    expect(urls.where((u) => u.startsWith('magnet:')).length, 1);
    expect(urls, isNot(contains('https://site.com/files/about.html')));
    expect(urls.where((u) => u.endsWith('movie.mp4')).length, 1);
    expect(l.firstWhere((e) => e.url.endsWith('movie.mp4')).label, 'Watch the movie');
  });

  test('images can be excluded; pages can be included', () {
    final noImg = extractLinks(html, 'https://site.com/page', includeImages: false);
    expect(noImg.any((e) => e.type == LinkType.image), isFalse);
    final withPages = extractLinks(html, 'https://site.com/page', includePages: true);
    expect(withPages.any((e) => e.url.endsWith('about.html')), isTrue);
  });

  test('classification', () {
    expect(classify('https://a/b/c.MKV'), LinkType.video);
    expect(classify('https://a/b.mp3?x=1'), LinkType.audio);
    expect(classify('https://a/b.docx'), LinkType.document);
    expect(classify('https://a/b.7z'), LinkType.archive);
    expect(classify('https://a/x.apk'), LinkType.app);
    expect(classify('https://a/x.m3u8'), LinkType.stream);
    expect(classify('magnet:?xt=urn:btih:abc'), LinkType.torrent);
    expect(classify('https://a/page'), LinkType.other);
  });

  test('urls in clipboard text', () {
    final u = urlsInText('دانلود کن: https://a.com/f.zip، و (https://b.org/x.mp4). also https://a.com/f.zip\nmagnet:?xt=urn:btih:abcd');
    expect(u, ['https://a.com/f.zip', 'https://b.org/x.mp4', 'magnet:?xt=urn:btih:abcd']);
    expect(urlsInText('no links here'), isEmpty);
  });
}
