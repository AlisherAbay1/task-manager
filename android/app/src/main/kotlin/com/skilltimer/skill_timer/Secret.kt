package com.skilltimer.skill_timer

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Доступ к Google. Ключ шифрования лежит в хранилище Android и не покидает телефон. */
class Secret(context: Context) {
    private val prefs = context.getSharedPreferences("secret", Context.MODE_PRIVATE)

    fun write(text: String) {
        val cipher = Cipher.getInstance(ALGORITHM)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val data = cipher.iv + cipher.doFinal(text.toByteArray())
        prefs.edit().putString(NAME, Base64.encodeToString(data, Base64.NO_WRAP)).apply()
    }

    /** `null`, если ничего нет или данные перенесли с другого телефона. */
    fun read(): String? {
        val data = Base64.decode(prefs.getString(NAME, null) ?: return null, Base64.NO_WRAP)
        return try {
            val cipher = Cipher.getInstance(ALGORITHM)
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, IV_SIZE))
            String(cipher.doFinal(data, IV_SIZE, data.size - IV_SIZE))
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(NAME, null) as SecretKey?)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                NAME,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALGORITHM = "AES/GCM/NoPadding"
        const val NAME = "google"
        const val IV_SIZE = 12
    }
}
