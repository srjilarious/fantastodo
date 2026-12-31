package com.fantastodo.app.data

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.fantastodo.app.FantastodoApplication
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.util.UUID
import java.util.concurrent.TimeUnit

/** A quick add that couldn't reach the server yet. */
@Serializable
data class PendingAdd(
    val id: String = UUID.randomUUID().toString(),
    val text: String,
    val listId: String? = null,
    val defaultDueDate: String? = null,
    /** Made with the wand: sort it with AI once it's sent. */
    val sort: Boolean = false,
)

/**
 * Capture never fails: a quick add made offline is kept here and sent by
 * [QuickAddWorker] as soon as there is a network. Items keep their order.
 */
class QuickAddQueue(private val context: Context, private val json: Json) {
    private val prefs = context.getSharedPreferences("quick_add_queue", Context.MODE_PRIVATE)
    private val serializer = ListSerializer(PendingAdd.serializer())

    @Synchronized
    fun pending(): List<PendingAdd> =
        prefs.getString(KEY, null)?.let { runCatching { json.decodeFromString(serializer, it) }.getOrNull() } ?: emptyList()

    @Synchronized
    fun add(entry: PendingAdd) {
        save(pending() + entry)
        schedule()
    }

    @Synchronized
    fun remove(id: String) = save(pending().filterNot { it.id == id })

    @Synchronized
    fun clear() = save(emptyList())

    private fun save(entries: List<PendingAdd>) {
        prefs.edit().putString(KEY, json.encodeToString(serializer, entries)).apply()
    }

    fun schedule() {
        val request = OneTimeWorkRequestBuilder<QuickAddWorker>()
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(context).enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.KEEP, request)
    }

    private companion object {
        const val KEY = "pending"
        const val WORK_NAME = "quick-add-queue"
    }
}

class QuickAddWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val container = (applicationContext as FantastodoApplication).container
        if (container.store.session.value == null) return Result.success() // Kept for after sign-in.

        for (entry in container.quickAddQueue.pending()) {
            try {
                container.api.quickAdd(entry.text, entry.listId, defaultDueDate = entry.defaultDueDate, sort = entry.sort)
                container.quickAddQueue.remove(entry.id)
            } catch (e: ApiException) {
                if (e.isNetwork || e.status >= 500) return Result.retry()
                // The server refused it for good (say, the list is gone): put
                // it in the Inbox instead so the words aren't lost.
                if (entry.listId != null) {
                    runCatching { container.api.quickAdd(entry.text, null, sort = entry.sort) }
                }
                container.quickAddQueue.remove(entry.id)
            }
        }
        container.refreshWidgets()
        return Result.success()
    }
}
