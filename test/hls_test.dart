import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/hls.dart';

void main() {
  final base = Uri.parse('https://cdn.example.com/vod/master.m3u8');

  test('master playlist: picks the best muxed variant', () {
    const m = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="en",DEFAULT=YES,URI="audio/en.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2"
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"
hd/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=3840x2160,AUDIO="aud"
uhd/index.m3u8
''';
    final p = parsePlaylist(m, base);
    expect(p.isMaster, isTrue);
    expect(p.variants.length, 3);
    expect(p.variants[1].resolution, '1920x1080');
    expect(p.audioGroups['aud'].toString(), 'https://cdn.example.com/vod/audio/en.m3u8');
    final best = pickBestVariant(p.variants, p.audioGroups);
    expect(best.uri.toString(), 'https://cdn.example.com/vod/hd/index.m3u8'); // 4K needs separate audio
    expect(pickBestVariant(p.variants, {}).bandwidth, 9000000);
  });

  test('media playlist: segments, keys, IVs, byte ranges, init map', () {
    const m = '''#EXTM3U
#EXT-X-VERSION:7
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:100
#EXT-X-MAP:URI="init.mp4",BYTERANGE="720@0"
#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.com/k1",IV=0x000102030405060708090a0b0c0d0e0f
#EXTINF:6.006,
seg100.m4s
#EXTINF:6.006,
#EXT-X-BYTERANGE:1000@2000
https://other.example.com/big.m4s
#EXT-X-BYTERANGE:500
#EXTINF:3.5,title, with comma
https://other.example.com/big.m4s
#EXT-X-KEY:METHOD=NONE
#EXTINF:2,
../plain.ts
#EXT-X-ENDLIST
''';
    final p = parsePlaylist(m, Uri.parse('https://cdn.example.com/vod/hd/index.m3u8'));
    expect(p.isMaster, isFalse);
    expect(p.segments.length, 4);
    expect(p.endList, isTrue);
    expect(p.isFmp4, isTrue);
    expect(p.mapUri.toString(), 'https://cdn.example.com/vod/hd/init.mp4');
    expect(p.mapLength, 720);
    expect(p.duration, closeTo(17.512, 1e-9));
    final s0 = p.segments[0];
    expect(s0.sequence, 100);
    expect(s0.uri.toString(), 'https://cdn.example.com/vod/hd/seg100.m4s');
    expect(s0.key!.method, 'AES-128');
    expect(s0.key!.uri.toString(), 'https://keys.example.com/k1');
    expect(s0.key!.iv, Uint8List.fromList(List.generate(16, (i) => i)));
    expect(p.segments[1].byteLength, 1000);
    expect(p.segments[1].byteOffset, 2000);
    expect(p.segments[2].byteOffset, 3000, reason: 'offset continues after previous range');
    expect(p.segments[2].byteLength, 500);
    expect(p.segments[3].key, isNull);
    expect(p.segments[3].uri.toString(), 'https://cdn.example.com/vod/plain.ts');
    expect(p.segments[3].sequence, 103);
  });

  test('rejects non-playlists', () {
    expect(() => parsePlaylist('<html></html>', base), throwsFormatException);
  });

  test('default IV is the sequence number (big endian)', () {
    expect(ivForSequence(0), Uint8List(16));
    final iv = ivForSequence(0x0102);
    expect(iv[14], 1);
    expect(iv[15], 2);
    expect(parseHexIv('0x1')!.last, 1);
  });

  test('AES-128-CBC decrypt round trip (PKCS7)', () {
    final key = Uint8List.fromList(List.generate(16, (i) => i * 7 & 0xff));
    final iv = ivForSequence(42);
    final plain = Uint8List.fromList(List.generate(188 * 50 + 3, (i) => i & 0xff));
    final enc = aes128Encrypt(plain, key, iv);
    expect(enc.length % 16, 0);
    expect(enc, isNot(equals(plain)));
    expect(aes128Decrypt(enc, key, iv), plain);
  });

  test('merge concatenates init + segments in order', () async {
    final d = Directory.systemTemp.createTempSync('hls');
    final parts = <String>[];
    for (var i = 0; i < 5; i++) {
      final f = File('${d.path}/$i.seg')..writeAsBytesSync(List.filled(10 + i, i));
      parts.add(f.path);
    }
    final init = File('${d.path}/init.mp4')..writeAsBytesSync([9, 9, 9]);
    final total = await mergeSegments(parts, '${d.path}/out.mp4', initPath: init.path);
    final out = File('${d.path}/out.mp4').readAsBytesSync();
    expect(total, 3 + 10 + 11 + 12 + 13 + 14);
    expect(out.length, total);
    expect(out.sublist(0, 3), [9, 9, 9]);
    expect(out.sublist(3, 13), List.filled(10, 0));
    expect(out.last, 4);
  });
}
