// File checksum (MD5, SHA-1, SHA-256, SHA-512), streamed in a background isolate.
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

const kHashAlgos = ['md5', 'sha1', 'sha256', 'sha512'];

Hash hashFor(String algo) => switch (algo.toLowerCase().replaceAll('-', '')) {
      'md5' => md5,
      'sha1' => sha1,
      'sha512' => sha512,
      _ => sha256,
    };

/// Guesses the algorithm from a pasted hex digest length.
String? algoForDigest(String hex) => switch (normalizeHash(hex).length) {
      32 => 'md5',
      40 => 'sha1',
      64 => 'sha256',
      128 => 'sha512',
      _ => null,
    };

String normalizeHash(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'[^0-9a-f]'), '');

bool hashMatches(String expected, String actual) =>
    normalizeHash(expected).isNotEmpty && normalizeHash(expected) == normalizeHash(actual);

Future<String> fileHash(String path, String algo) async =>
    (await hashFor(algo).bind(File(path).openRead()).first).toString();

/// Same as [fileHash] but off the UI isolate (large files).
Future<String> fileHashIsolate(String path, String algo) => Isolate.run(() => fileHash(path, algo));
