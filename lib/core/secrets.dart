// v2.0: encrypted secrets (Android Keystore AES-GCM via the native
// `neondl/crypto` channel, see Crypto.kt). Fail-open by design: when the
// crypto layer is unavailable (old device, no activity, non-Android) values
// are stored as before, so nothing breaks — only the protection is lost.
import 'package:flutter/services.dart';

import 'models.dart' show AppSettings, ProxyConfig;

const _ch = MethodChannel('neondl/crypto');
const _prefix = 'enc:v1:'; // marks a value as Keystore-encrypted
const _encForBackup = 'enc:b1:'; // portable encrypted form (backup export opt-in)

bool _available = true;

/// Encrypts a secret for local storage. Returns `enc:v1:<b64>` on success or
/// the plain value when the crypto channel is unavailable (fail-open).
Future<String> protectSecret(String plain) async {
  if (plain.isEmpty || !_available || plain.startsWith(_prefix)) return plain;
  try {
    final s = await _ch.invokeMethod<String>('encrypt', {'value': plain});
    if (s == null || s.isEmpty) return plain;
    return '$_prefix$s';
  } catch (_) {
    _available = false;
    return plain;
  }
}

/// Reverses [protectSecret]. Anything that is not marked `enc:v1:` (or cannot
/// be decrypted) is returned as-is.
Future<String> unprotectSecret(String stored) async {
  if (!stored.startsWith(_prefix)) return stored;
  try {
    final s = await _ch.invokeMethod<String>('decrypt', {'value': stored.substring(_prefix.length)});
    return s ?? stored;
  } catch (_) {
    // crypto lost (app data restored on another device): return empty so the
    // caller keeps working instead of sending a broken password.
    return '';
  }
}

/// Encrypts for a *backup export* (opt-in only). Uses the same Keystore key,
/// but with a distinct marker so imports on another device can tell the
/// difference and simply drop the value (Keystore keys don't travel).
Future<String> encryptForBackup(String plain) async {
  if (plain.isEmpty) return '';
  try {
    final s = await _ch.invokeMethod<String>('encrypt', {'value': plain});
    if (s == null || s.isEmpty) return '';
    return '$_encForBackup$s';
  } catch (_) {
    return '';
  }
}

/// Scrubs secrets out of settings for a default backup export: passwords in
/// the proxy config (and any encrypted leftovers) are removed.
AppSettings settingsWithoutSecrets(AppSettings s) {
  final out = s;
  out.proxy = ProxyConfig(type: s.proxy.type, host: s.proxy.host, port: s.proxy.port, user: s.proxy.user, pass: '');
  return out;
}
