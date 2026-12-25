package com.fantastodo.app.push

import android.content.Context
import android.os.Build
import android.util.Log
import com.fantastodo.app.BuildConfig
import com.fantastodo.app.data.ApiClient
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.SessionStore
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import org.unifiedpush.android.connector.UnifiedPush

/** What the settings screen shows about push delivery. */
data class PushStatus(val provider: String? = null, val registered: Boolean = false, val problem: String? = null)

/**
 * Picks a push provider and keeps the server's device registration
 * (POST /api/devices) in step with this phone's token.
 *
 * FCM is used when the build has Firebase settings (fantastodo.fcm.*).
 * Otherwise UnifiedPush, through whichever distributor app is installed
 * (ntfy, NextPush...), which suits self-hosted servers without Google.
 */
class PushRegistrar(
    private val context: Context,
    private val api: ApiClient,
    private val store: SessionStore,
    private val scope: CoroutineScope,
) {
    private val prefs = context.getSharedPreferences("push", Context.MODE_PRIVATE)

    private val _status = MutableStateFlow(PushStatus())
    val status: StateFlow<PushStatus> = _status

    val fcmConfigured: Boolean
        get() = BuildConfig.FCM_PROJECT_ID.isNotBlank() && BuildConfig.FCM_APPLICATION_ID.isNotBlank()

    /** Call after sign-in and on each app start while signed in. */
    fun start() {
        if (fcmConfigured) {
            startFcm()
            return
        }

        val distributors = UnifiedPush.getDistributors(context)
        if (distributors.isEmpty()) {
            _status.value = PushStatus(
                problem = "No push app found. Install ntfy (or another UnifiedPush app) to get reminders.",
            )
            return
        }

        // Keep the distributor chosen before while it is still installed.
        val saved = UnifiedPush.getSavedDistributor(context)
        if (saved == null || saved !in distributors) {
            UnifiedPush.saveDistributor(context, distributors.first())
        }
        // The distributor answers through UnifiedPushService.onNewEndpoint.
        UnifiedPush.register(context, INSTANCE, "Fantastodo reminders", null)
    }

    private fun startFcm() {
        ensureFirebase()
        @Suppress("DEPRECATION")
        FirebaseMessaging.getInstance().token
            .addOnSuccessListener { token -> onNewToken(PROVIDER_FCM, token) }
            .addOnFailureListener { e -> _status.value = PushStatus(PROVIDER_FCM, problem = "FCM unavailable: ${e.message}") }
    }

    /** A provider handed out a new token or endpoint. */
    fun onNewToken(provider: String, token: String) {
        prefs.edit().putString(KEY_PROVIDER, provider).putString(KEY_TOKEN, token).apply()
        upload(provider, token)
    }

    /** The distributor dropped us (for example, ntfy was uninstalled). */
    fun onUnregistered() {
        val token = prefs.getString(KEY_TOKEN, null)
        prefs.edit().clear().apply()
        _status.value = PushStatus(problem = "The push app unregistered Fantastodo.")
        if (token != null) scope.launch { runCatching { api.unregisterDevice(token) } }
    }

    fun onRegistrationFailed(reason: String) {
        _status.value = PushStatus(PROVIDER_UNIFIED_PUSH, problem = "Push registration failed: $reason")
    }

    /** Before sign-out: stop this phone getting the old account's reminders. */
    suspend fun unregisterFromServer() {
        val token = prefs.getString(KEY_TOKEN, null) ?: return
        runCatching { api.unregisterDevice(token) }
    }

    private fun upload(provider: String, token: String) {
        if (store.session.value == null) return // Sent after the next sign-in.

        scope.launch {
            try {
                api.registerDevice(provider, token, Build.MODEL ?: "Android")
                _status.value = PushStatus(provider, registered = true)
            } catch (e: ApiException) {
                Log.w(TAG, "Registering push device failed: ${e.displayMessage()}")
                _status.value = PushStatus(provider, problem = e.displayMessage())
            }
        }
    }

    private fun ensureFirebase() {
        if (FirebaseApp.getApps(context).isNotEmpty()) return
        val options = FirebaseOptions.Builder()
            .setProjectId(BuildConfig.FCM_PROJECT_ID)
            .setApplicationId(BuildConfig.FCM_APPLICATION_ID)
            .setApiKey(BuildConfig.FCM_API_KEY)
            .setGcmSenderId(BuildConfig.FCM_SENDER_ID)
            .build()
        FirebaseApp.initializeApp(context, options)
    }

    companion object {
        // The server's provider names (docs/api.md).
        const val PROVIDER_UNIFIED_PUSH = "unified_push"
        const val PROVIDER_FCM = "fcm"
        const val INSTANCE = "default"
        private const val KEY_PROVIDER = "provider"
        private const val KEY_TOKEN = "token"
        private const val TAG = "PushRegistrar"
    }
}
