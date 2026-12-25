package com.fantastodo.app.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.fantastodo.app.MainActivity
import com.fantastodo.app.R
import com.fantastodo.app.data.PushPayload
import kotlinx.serialization.json.Json

/**
 * Where a notification (or a widget tap) should land. Built from the web
 * path the server puts in the payload: `/lists/<id>` or
 * `/lists/<id>/items/<item_id>`.
 */
data class DeepLink(val listId: String? = null, val itemId: String? = null) {
    companion object {
        private val pathPattern = Regex("^/lists/([0-9a-f-]{36})(?:/items/([0-9a-f-]{36}))?")

        fun fromPath(path: String?): DeepLink? {
            val match = path?.let(pathPattern::find) ?: return null
            return DeepLink(match.groupValues[1], match.groupValues[2].ifEmpty { null })
        }

        fun fromIntent(intent: Intent): DeepLink? {
            val listId = intent.getStringExtra(EXTRA_LIST_ID)
            val itemId = intent.getStringExtra(EXTRA_ITEM_ID)
            return if (listId == null && itemId == null) null else DeepLink(listId, itemId)
        }

        fun intent(context: Context, link: DeepLink): Intent =
            Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                link.listId?.let { putExtra(EXTRA_LIST_ID, it) }
                link.itemId?.let { putExtra(EXTRA_ITEM_ID, it) }
            }

        const val EXTRA_LIST_ID = "fantastodo.list_id"
        const val EXTRA_ITEM_ID = "fantastodo.item_id"
    }
}

/** Shows reminders and assignment notices from push messages. */
class Notifier(private val context: Context, private val json: Json) {
    init {
        createChannels()
    }

    fun showFromJson(text: String) {
        val payload = runCatching { json.decodeFromString(PushPayload.serializer(), text) }.getOrElse {
            Log.w(TAG, "Ignoring a push that isn't a Fantastodo notification: ${it.message}")
            return
        }
        show(payload)
    }

    fun show(payload: PushPayload) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return

        val key = payload.tag ?: payload.url ?: payload.title
        val link = DeepLink.fromPath(payload.url) ?: DeepLink()
        val pending = PendingIntent.getActivity(
            context,
            key.hashCode(),
            DeepLink.intent(context, link),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val shared = payload.tag?.startsWith("assigned:") == true || payload.tag == "test"
        val channel = if (shared) CHANNEL_SHARED else CHANNEL_REMINDERS
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ContextCompat.getColor(context, R.color.brand))
            .setContentTitle(payload.title)
            .setContentText(payload.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(payload.body))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .build()

        // The same tag replaces the earlier notification (a repeating item's next reminder).
        NotificationManagerCompat.from(context).notify(key.hashCode(), notification)
    }

    private fun createChannels() {
        val manager = context.getSystemService(NotificationManager::class.java)
        listOf(
            NotificationChannel(CHANNEL_REMINDERS, "Reminders", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Reminders for items with a due time"
            },
            NotificationChannel(CHANNEL_SHARED, "Shared lists", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "Items assigned to you, and test notifications"
            },
        ).forEach(manager::createNotificationChannel)
    }

    private companion object {
        const val TAG = "Notifier"
        const val CHANNEL_REMINDERS = "reminders"
        const val CHANNEL_SHARED = "shared"
    }
}
