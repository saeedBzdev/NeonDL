import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:neondl/core/checksum.dart';
import 'package:neondl/core/dup.dart';

void main() {
  group('checksum', () {
    late File f;
    setUpAll(() async {
      f = File('${Directory.systemTemp.createTempSync('ck').path}/abc.txt');
      await f.writeAsString('abc');
    });
    test('known vectors for "abc"', () async {
      expect(await fileHash(f.path, 'md5'), '900150983cd24fb0d6963f7d28e17f72');
      expect(await fileHash(f.path, 'sha1'), 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(await fileHash(f.path, 'sha256'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(await fileHash(f.path, 'sha512'),
          'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f');
    });
    test('isolate variant matches', () async {
      expect(await fileHashIsolate(f.path, 'sha256'), await fileHash(f.path, 'sha256'));
    });
    test('algorithm detection and comparison', () {
      expect(algoForDigest('900150983cd24fb0d6963f7d28e17f72'), 'md5');
      expect(algoForDigest('A9993E36 4706816A BA3E2571 7850C26C 9CD0D89D'), 'sha1');
      expect(algoForDigest('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'), 'sha256');
      expect(algoForDigest('xyz'), isNull);
      expect(hashMatches('  BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD\n',
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'), isTrue);
      expect(hashMatches('', 'abc'), isFalse);
      expect(hashMatches('00', 'ff'), isFalse);
    });
  });

  group('duplicate naming', () {
    test('adds (1), (2) ... before the extension', () {
      final existing = {'movie.mp4', 'movie (1).mp4'};
      expect(uniqueName('movie.mp4', existing.contains), 'movie (2).mp4');
      expect(uniqueName('new.mp4', existing.contains), 'new.mp4');
      expect(uniqueName('movie (1).mp4', existing.contains), 'movie (2).mp4');
    });
    test('keeps double extensions and extension-less names', () {
      expect(uniqueName('src.tar.gz', {'src.tar.gz'}.contains), 'src (1).tar.gz');
      expect(uniqueName('README', {'README'}.contains), 'README (1)');
      expect(splitExt('a.b.c.zip'), ('a.b.c', '.zip'));
      expect(splitExt('.hidden'), ('.hidden', ''));
    });
  });
}
