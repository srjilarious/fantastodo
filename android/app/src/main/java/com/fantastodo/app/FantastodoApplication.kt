package com.fantastodo.app

import android.app.Application
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.fantastodo.app.data.ApiClient
import com.fantastodo.app.data.PhoenixSocket
import com.fantastodo.app.data.QuickAddQueue
import com.fantastodo.app.data.SessionStore
import com.fantastodo.app.push.Notifier
import com.fantastodo.app.push.PushRegistrar
import com.fantastodo.app.ui.Format
import com.fantastodo.app.widget.ListsWidget
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNamingStrategy
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.time.ZoneId

/** The app's long-lived objects, built once in [FantastodoApplication]. */
class AppContainer(val app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @OptIn(ExperimentalSerializationApi::class)
    val json = Json {
        ignoreUnknownKeys = true
        explicitNulls = false
        coerceInputValues = true
        namingStrategy = JsonNamingStrategy.SnakeCase
    }

    val store = SessionStore(app, json)
    val api = ApiClient(store, json)
    val socket = PhoenixSocket(scope, api.http, store, api, json)
    val notifier = Notifier(app, json)
    val push = PushRegistrar(app, api, store, scope)
    val quickAddQueue = QuickAddQueue(app, json)

    private val _listsChanged = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** The list tree or open counts changed (from the socket or this app). */
    val listsChanged: SharedFlow<Unit> = _listsChanged

    @Volatile
    private var appVisible = false

    fun start() {
        scope.launch {
            store.session.collect { session ->
                Format.zone = session?.me?.timezone?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: ZoneId.systemDefault()
            }
        }

        scope.launch {
            store.session.distinctUntilChangedBy { it?.me?.id }.collect { session ->
                socket.leave(LISTS_TOPIC)
                if (session == null) {
                    socket.disconnect()
                } else {
                    socket.join(LISTS_TOPIC)
                    if (appVisible) socket.connect()
                    push.start()
                    quickAddQueue.schedule()
                    syncTimezone()
                    refreshMe()
                }
                refreshWidgets()
            }
        }

        scope.launch {
            socket.messages.collect { message ->
                if (message.topic == LISTS_TOPIC && message.event == "lists_changed") {
                    _listsChanged.tryEmit(Unit)
                    refreshWidgets()
                }
            }
        }

        // Keep the socket only while the app is visible.
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                appVisible = true
                if (store.session.value != null) {
                    socket.connect()
                    scope.launch { refreshMe() }
                }
            }

            override fun onStop(owner: LifecycleOwner) {
                appVisible = false
                socket.disconnect()
            }
        })
    }

    /** Something changed here; tell open screens and the home screen widgets. */
    fun changed() {
        _listsChanged.tryEmit(Unit)
        refreshWidgets()
    }

    fun refreshWidgets() {
        scope.launch { runCatching { ListsWidget.refreshAll(app) } }
    }

    suspend fun signOut() {
        push.unregisterFromServer()
        runCatching { api.logout() }
        store.clear()
    }

    // Settings made on the website (like AI sorting) show up here on the
    // next start or return to the app.
    private suspend fun refreshMe() {
        runCatching { store.updateMe(api.me()) }
        refreshWidgets()
    }

    // Accounts made on the web or by SSO may still be on UTC; use the
    // phone's zone so "today" and reminders line up.
    private suspend fun syncTimezone() {
        val me = store.session.value?.me ?: return
        val zone = ZoneId.systemDefault().id
        if (me.timezone == "Etc/UTC" && zone != "Etc/UTC" && zone != "UTC") {
            runCatching { store.updateMe(api.updateMe(buildJsonObject { put("timezone", zone) })) }
        }
    }

    companion object {
        const val LISTS_TOPIC = "lists"
    }
}

class FantastodoApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
        // A small DataStore read; the first screen depends on it.
        runBlocking { container.store.load() }
        container.start()
    }
}
