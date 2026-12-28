package com.neondl.neondl

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * v2.0: AES-GCM encryption of stored secrets (proxy password) with a key held
 * in the Android Keystore (StrongBox-unavailable devices just use TEE/SoW).
 * Fail-open: every failure returns null so the Dart side stores the value
 * as before instead of breaking.
 */
object Crypto {
    private const val KEY_ALIAS = "neondl_secrets_v1"
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val GCM_TAG_BITS = 128

    private fun key(): SecretKey? = try {
        val ks = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey) ?: run {
            val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
            gen.init(
                KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            gen.generateKey()
        }
    } catch (_: Exception) { null }

    /** Returns Base64(iv + ciphertext), or null when crypto is unavailable. */
    fun encrypt(plain: String): String? = try {
        val k = key() ?: return null
        val iv = ByteArray(12).also { SecureRandom().nextBytes(it) }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, k, GCMParameterSpec(GCM_TAG_BITS, iv))
        val out = c.doFinal(plain.toByteArray(Charsets.UTF_8))
        Base64.encodeToString(iv + out, Base64.NO_WRAP)
    } catch (_: Exception) { null }

    /** Reverses [encrypt]; null on any failure. */
    fun decrypt(b64: String): String? = try {
        val k = key() ?: return null
        val raw = Base64.decode(b64, Base64.NO_WRAP)
        if (raw.size < 13) return null
        val iv = raw.copyOfRange(0, 12)
        val data = raw.copyOfRange(12, raw.size)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, k, GCMParameterSpec(GCM_TAG_BITS, iv))
        String(c.doFinal(data), Charsets.UTF_8)
    } catch (_: Exception) { null }

    /** Handles the Dart side of the `neondl/crypto` channel. */
    val handler = MethodChannel.MethodCallHandler { call, result ->
        when (call.method) {
            "encrypt" -> result.success(encrypt(call.argument<String>("value") ?: ""))
            "decrypt" -> result.success(decrypt(call.argument<String>("value") ?: ""))
            else -> result.notImplemented()
        }
    }
}
