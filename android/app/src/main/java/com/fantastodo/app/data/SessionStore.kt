package com.fantastodo.app.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.fantastodo.app.BuildConfig
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

private val Context.dataStore by preferencesDataStore(name = "session")

data class Session(val accessToken: String, val refreshToken: String, val me: Me)

/**
 * The server address and the signed-in session. Anyone can host
 * Fantastodo, so the server is chosen on the sign-in screen; the build's
 * default only fills the field.
 *
 * Tokens are encrypted with an Android Keystore key before they reach disk,
 * and kept in memory so OkHttp can read them without suspending. Call
 * [load] once at startup.
 */
class SessionStore(private val context: Context, private val json: Json) {
    private val serverKey = stringPreferencesKey("server_url")
    private val accessKey = stringPreferencesKey("access_token")
    private val refreshKey = stringPreferencesKey("refresh_token")
    private val meKey = stringPreferencesKey("me")
    private val pkceKey = stringPreferencesKey("pkce_verifier")

    private val _session = MutableStateFlow<Session?>(null)
    val session: StateFlow<Session?> = _session

    private val _serverUrl = MutableStateFlow(BuildConfig.DEFAULT_SERVER)
    val serverUrl: StateFlow<String> = _serverUrl

    suspend fun load() {
        val prefs = context.dataStore.data.first()
        prefs[serverKey]?.let { _serverUrl.value = it }

        val access = prefs[accessKey]?.let(::decrypt)
        val refresh = prefs[refreshKey]?.let(::decrypt)
        val me = prefs[meKey]?.let { runCatching { json.decodeFromString(Me.serializer(), it) }.getOrNull() }
        if (access != null && refresh != null && me != null) {
            _session.value = Session(access, refresh, me)
        }
    }

    suspend fun setServerUrl(url: String) {
        val trimmed = normalizeServer(url)
        _serverUrl.value = trimmed
        context.dataStore.edit { it[serverKey] = trimmed }
    }

    suspend fun signIn(tokens: Tokens, me: Me) = save(Session(tokens.accessToken, tokens.refreshToken, me))

    suspend fun updateTokens(tokens: Tokens) {
        val current = _session.value ?: return
        save(current.copy(accessToken = tokens.accessToken, refreshToken = tokens.refreshToken))
    }

    suspend fun updateMe(me: Me) {
        val current = _session.value ?: return
        save(current.copy(me = me))
    }

    suspend fun clear() {
        _session.value = null
        context.dataStore.edit {
            it.remove(accessKey)
            it.remove(refreshKey)
            it.remove(meKey)
        }
    }

    // The PKCE verifier has to survive the trip through the browser, during
    // which Android may stop the app.
    suspend fun savePkceVerifier(verifier: String) {
        context.dataStore.edit { it[pkceKey] = encrypt(verifier) }
    }

    suspend fun takePkceVerifier(): String? {
        val stored = context.dataStore.data.first()[pkceKey] ?: return null
        context.dataStore.edit { it.remove(pkceKey) }
        return decrypt(stored)
    }

    // Disk first: publishing the session swaps the sign-in screen out, which
    // cancels the coroutine that called this.
    private suspend fun save(session: Session) {
        withContext(NonCancellable) {
            context.dataStore.edit {
                it[accessKey] = encrypt(session.accessToken)
                it[refreshKey] = encrypt(session.refreshToken)
                it[meKey] = json.encodeToString(Me.serializer(), session.me)
            }
        }
        _session.value = session
    }

    // Keystore AES-GCM. The stored form is base64(iv || ciphertext).

    private fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val out = cipher.iv + cipher.doFinal(plain.toByteArray())
        return Base64.encodeToString(out, Base64.NO_WRAP)
    }

    private fun decrypt(stored: String): String? = runCatching {
        val bytes = Base64.decode(stored, Base64.NO_WRAP)
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_LENGTH))
        String(cipher.doFinal(bytes, IV_LENGTH, bytes.size - IV_LENGTH))
    }.getOrNull()

    private fun key(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build()
        )
        return generator.generateKey()
    }

    companion object {
        private const val KEY_ALIAS = "fantastodo_session"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_LENGTH = 12

        /** "todo.example.com/" -> "https://todo.example.com". */
        fun normalizeServer(url: String): String {
            val trimmed = url.trim().trimEnd('/')
            return if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) trimmed else "https://$trimmed"
        }
    }
}
