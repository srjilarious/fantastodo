package com.fantastodo.app.push

import com.fantastodo.app.FantastodoApplication
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.unifiedpush.android.connector.FailedReason
import org.unifiedpush.android.connector.PushService
import org.unifiedpush.android.connector.data.PushEndpoint
import org.unifiedpush.android.connector.data.PushMessage

/**
 * Receives UnifiedPush events from the distributor app. The server POSTs
 * the notification JSON as-is, so the message body is the payload.
 */
class UnifiedPushService : PushService() {
    private val container get() = (application as FantastodoApplication).container

    override fun onNewEndpoint(endpoint: PushEndpoint, instance: String) {
        container.push.onNewToken(PushRegistrar.PROVIDER_UNIFIED_PUSH, endpoint.url)
    }

    override fun onMessage(message: PushMessage, instance: String) {
        container.notifier.showFromJson(String(message.content, Charsets.UTF_8))
    }

    override fun onRegistrationFailed(reason: FailedReason, instance: String) {
        container.push.onRegistrationFailed(reason.name)
    }

    override fun onUnregistered(instance: String) {
        container.push.onUnregistered()
    }
}

/** Receives FCM data messages; the payload JSON is in `data["payload"]`. */
class FcmService : FirebaseMessagingService() {
    private val container get() = (application as FantastodoApplication).container

    @Suppress("OVERRIDE_DEPRECATION")
    override fun onNewToken(token: String) {
        container.push.onNewToken(PushRegistrar.PROVIDER_FCM, token)
    }

    override fun onMessageReceived(message: RemoteMessage) {
        message.data["payload"]?.let(container.notifier::showFromJson)
    }
}
