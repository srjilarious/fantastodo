package com.fantastodo.app.data

import android.util.Log
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** A message the server pushed on a channel. */
data class ChannelMessage(val topic: String, val event: String, val payload: JsonObject)

/**
 * A minimal Phoenix Channels client (protocol v2: every frame is the JSON
 * array `[join_ref, ref, topic, event, payload]`).
 *
 * Topics joined with [join] stay joined across reconnects until [leave].
 * The socket reconnects with backoff; when the server refuses the connection
 * (an expired access token), it refreshes the session first.
 */
class PhoenixSocket(
    private val scope: CoroutineScope,
    private val http: OkHttpClient,
    private val store: SessionStore,
    private val api: ApiClient,
    private val json: Json,
) {
    private val _messages = MutableSharedFlow<ChannelMessage>(extraBufferCapacity = 64)
    val messages: Flow<ChannelMessage> = _messages

    private val joinedTopics = mutableMapOf<String, Int>() // topic -> number of joiners
    private var webSocket: WebSocket? = null
    private var connected = false
    private var wanted = false
    private var ref = 0
    private var heartbeatJob: Job? = null
    private var reconnectJob: Job? = null
    private var failures = 0

    fun messagesFor(topic: String): Flow<ChannelMessage> = messages.filter { it.topic == topic }

    @Synchronized
    fun connect() {
        wanted = true
        if (webSocket != null) return
        val session = store.session.value ?: return

        val wsBase = store.serverUrl.value.replaceFirst("http", "ws")
        val request = Request.Builder()
            .url("$wsBase/api/socket/websocket?token=${session.accessToken}&vsn=2.0.0")
            .build()
        webSocket = http.newWebSocket(request, Listener())
    }

    @Synchronized
    fun disconnect() {
        wanted = false
        reconnectJob?.cancel()
        heartbeatJob?.cancel()
        webSocket?.close(1000, "bye")
        webSocket = null
        connected = false
    }

    /** Joins a topic. Calls are counted, so two screens can share a topic. */
    @Synchronized
    fun join(topic: String) {
        val count = joinedTopics[topic] ?: 0
        joinedTopics[topic] = count + 1
        if (count == 0 && connected) sendJoin(topic)
    }

    @Synchronized
    fun leave(topic: String) {
        val count = joinedTopics[topic] ?: return
        if (count > 1) {
            joinedTopics[topic] = count - 1
        } else {
            joinedTopics.remove(topic)
            if (connected) send(null, topic, "phx_leave")
        }
    }

    private fun sendJoin(topic: String) {
        val joinRef = nextRef()
        send(joinRef, topic, "phx_join")
    }

    private fun send(joinRef: String?, topic: String, event: String) {
        val frame = JsonArray(
            listOf(
                joinRef?.let(::JsonPrimitive) ?: JsonNull,
                JsonPrimitive(nextRef()),
                JsonPrimitive(topic),
                JsonPrimitive(event),
                JsonObject(emptyMap()),
            )
        )
        webSocket?.send(frame.toString())
    }

    private fun nextRef(): String {
        ref += 1
        return ref.toString()
    }

    // Callbacks from a socket that was already replaced or closed are ignored.

    @Synchronized
    private fun onOpen(socket: WebSocket) {
        if (socket !== webSocket) return
        connected = true
        failures = 0
        joinedTopics.keys.forEach(::sendJoin)
        heartbeatJob?.cancel()
        heartbeatJob = scope.launch {
            while (isActive) {
                delay(HEARTBEAT_MS)
                synchronized(this@PhoenixSocket) { send(null, "phoenix", "heartbeat") }
            }
        }
    }

    @Synchronized
    private fun onDropped(socket: WebSocket, refused: Boolean) {
        if (socket !== webSocket) return
        connected = false
        webSocket = null
        heartbeatJob?.cancel()
        if (!wanted) return

        failures += 1
        val wait = BACKOFF_MS[minOf(failures - 1, BACKOFF_MS.lastIndex)]
        reconnectJob?.cancel()
        reconnectJob = scope.launch {
            if (refused && !api.refreshNow()) return@launch // Signed out.
            delay(wait)
            connect()
        }
    }

    private inner class Listener : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) = this@PhoenixSocket.onOpen(webSocket)

        override fun onMessage(webSocket: WebSocket, text: String) {
            val frame = runCatching { json.parseToJsonElement(text).jsonArray }.getOrNull() ?: return
            if (frame.size != 5) return
            val topic = frame[2].jsonPrimitive.contentOrNull ?: return
            val event = frame[3].jsonPrimitive.contentOrNull ?: return
            val payload = frame[4] as? JsonObject ?: return

            // Replies to joins and heartbeats carry no app data.
            if (event == "phx_reply" || event == "phx_close") return
            if (event == "phx_error") {
                Log.w(TAG, "Channel $topic crashed on the server; rejoining")
                synchronized(this@PhoenixSocket) { if (joinedTopics.containsKey(topic)) sendJoin(topic) }
                return
            }
            _messages.tryEmit(ChannelMessage(topic, event, payload))
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = onDropped(webSocket, refused = false)

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            Log.i(TAG, "Socket dropped: ${t.message} (${response?.code})")
            onDropped(webSocket, refused = response?.code == 403)
        }
    }

    private companion object {
        const val TAG = "PhoenixSocket"
        const val HEARTBEAT_MS = 30_000L
        val BACKOFF_MS = longArrayOf(1_000, 2_000, 5_000, 10_000, 30_000)
    }
}
