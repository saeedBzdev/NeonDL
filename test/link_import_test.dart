import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/links.dart';

void main() {
  group('linksFromTextFile (Settings → Import links from text file)', () {
    test('one link per line, CRLF line endings and a UTF-8 BOM', () {
      const text = '\ufeffhttps://a.com/file1.zip\r\nhttp://b.org/movie.mkv\r\n\r\nmagnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=linux\r\n';
      expect(linksFromTextFile(text), [
        'https://a.com/file1.zip',
        'http://b.org/movie.mkv',
        'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=linux',
      ]);
    });

    test('links anywhere in free text, punctuation and brackets trimmed', () {
      const text = 'Download (https://cdn.x.io/a.iso), also see <https://y.net/b.pdf>. '
          'Markdown [c](https://z.com/c.mp3); and "https://q.com/d.apk"!';
      expect(linksFromTextFile(text), ['https://cdn.x.io/a.iso', 'https://y.net/b.pdf', 'https://z.com/c.mp3', 'https://q.com/d.apk']);
    });

    test('Persian / Chinese text around links', () {
      const text = 'لینک اول: https://a.ir/فیلم.mp4، لینک دوم https://b.ir/x.zip؛ تمام\n下载：https://c.cn/y.rar，谢谢。';
      expect(linksFromTextFile(text), ['https://a.ir/فیلم.mp4', 'https://b.ir/x.zip', 'https://c.cn/y.rar']);
    });

    test('de-duplicates, keeps order, case-insensitive scheme', () {
      const text = 'HTTPS://A.com/1.zip\nhttps://b.com/2.zip\nHTTPS://A.com/1.zip\nhttps://b.com/2.zip';
      expect(linksFromTextFile(text), ['HTTPS://A.com/1.zip', 'https://b.com/2.zip']);
    });

    test('ignores non http/https/ftp/magnet schemes, bare hosts and broken links', () {
      // ftp:// is a supported download scheme since v1.2
      const text = 'ftp://old.net/f.zip\nwww.example.com/file.zip\nmailto:a@b.c\nhttps://\nmagnet:?dn=no-hash\nfile:///sdcard/x.txt\nhttps://ok.com/f.7z';
      expect(linksFromTextFile(text), ['ftp://old.net/f.zip', 'https://ok.com/f.7z']);
    });

    test('query strings and fragments are kept intact', () {
      const text = 'https://dl.site.com/get?id=42&token=a%2Fb#part https://s.com/v.m3u8?x=1';
      expect(linksFromTextFile(text), ['https://dl.site.com/get?id=42&token=a%2Fb#part', 'https://s.com/v.m3u8?x=1']);
    });

    test('empty / link-free file', () {
      expect(linksFromTextFile(''), isEmpty);
      expect(linksFromTextFile('just some notes\nno links here'), isEmpty);
    });

    test('large file with many links', () {
      final text = List.generate(2000, (i) => 'https://mirror.example.com/part$i.bin').join('\n');
      final r = linksFromTextFile(text);
      expect(r.length, 2000);
      expect(r.last, 'https://mirror.example.com/part1999.bin');
    });
  });
}
