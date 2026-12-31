package com.fantastodo.app.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.Authenticator
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.Route
import java.io.IOException
import java.util.concurrent.TimeUnit

/** An error answer from the API, or a network failure (status 0). */
class ApiException(
    val status: Int,
    val code: String,
    override val message: String,
    val fields: Map<String, List<String>> = emptyMap(),
) : Exception(message) {
    val isNetwork get() = status == 0

    /** The message to show: the first field error when there is one. */
    fun displayMessage(): String =
        fields.entries.firstOrNull()?.let { (field, errors) -> "${field.replace('_', ' ')} ${errors.first()}" } ?: message
}

@Serializable
private data class ErrorBody(val code: String, val message: String, val fields: Map<String, List<String>>? = null)

@Serializable
private data class ErrorEnvelope(val error: ErrorBody)

/**
 * The Fantastodo REST API (docs/api.md). One function per endpoint, so
 * screens never build URLs themselves.
 *
 * A 401 triggers one token refresh and a retry. When the refresh token is
 * rejected too, the session is cleared and the app returns to sign-in.
 */
class ApiClient(private val store: SessionStore, private val json: Json) {
    private val jsonType = "application/json".toMediaType()
    private val refreshLock = Any()

    /** Shared by REST and the socket. */
    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .authenticator(RefreshingAuthenticator())
        .build()

    // Without the authenticator, so a refresh can never trigger another refresh.
    private val plainHttp: OkHttpClient = http.newBuilder().authenticator(Authenticator.NONE).build()

    // ---- Auth ---------------------------------------------------------------

    /** Sign-in options of the server at `server` (before it is saved). */
    suspend fun providers(server: String): Providers =
        decode(execute("GET", "/api/auth/providers", null, authenticated = false, server = server), Providers.serializer())

    suspend fun login(email: String, password: String, deviceName: String): Tokens =
        decode(
            execute("POST", "/api/auth/login", buildJsonObject {
                put("email", email)
                put("password", password)
                put("device_name", deviceName)
            }, authenticated = false),
            Tokens.serializer(),
        )

    suspend fun exchangeSsoCode(code: String, verifier: String, deviceName: String): Tokens =
        decode(
            execute("POST", "/api/auth/sso/token", buildJsonObject {
                put("code", code)
                put("code_verifier", verifier)
                put("device_name", deviceName)
            }, authenticated = false),
            Tokens.serializer(),
        )

    suspend fun logout() {
        execute("DELETE", "/api/auth/session", null)
    }

    // ---- Me -----------------------------------------------------------------

    suspend fun me(): Me = field("GET", "/api/me", null, "user", Me.serializer())

    /** The user for a token pair that isn't saved yet (right after sign-in). */
    suspend fun me(tokens: Tokens): Me {
        val text = execute("GET", "/api/me", null, authenticated = false, bearer = tokens.accessToken)
        val element = json.parseToJsonElement(text) as JsonObject
        return json.decodeFromJsonElement(Me.serializer(), element["user"] ?: JsonNull)
    }

    suspend fun updateMe(changes: JsonObject): Me = field("PATCH", "/api/me", changes, "user", Me.serializer())

    // ---- Lists --------------------------------------------------------------

    suspend fun lists(): ListTree = decode(execute("GET", "/api/lists", null), ListTree.serializer())

    suspend fun list(id: String): ListDetail = decode(execute("GET", "/api/lists/$id", null), ListDetail.serializer())

    suspend fun createList(name: String, kind: String, parentId: String?): TodoList =
        field("POST", "/api/lists", buildJsonObject {
            put("name", name)
            put("kind", kind)
            put("parent_id", parentId?.let(::JsonPrimitive) ?: JsonNull)
        }, "list", TodoList.serializer())

    suspend fun createSection(listId: String, name: String): Section =
        field("POST", "/api/lists/$listId/sections", buildJsonObject { put("name", name) }, "section", Section.serializer())

    /** Deletes a section; its items move to no section. */
    suspend fun deleteSection(id: String) {
        execute("DELETE", "/api/sections/$id", null)
    }

    suspend fun resetList(id: String) {
        execute("POST", "/api/lists/$id/reset", null)
    }

    // ---- Items --------------------------------------------------------------

    /**
     * Quick add. With `sort`, the text goes in as said and the server queues
     * an AI sort (or does a plain quick add if AI sorting isn't set up).
     */
    suspend fun quickAdd(
        text: String,
        listId: String?,
        sectionId: String? = null,
        defaultDueDate: String? = null,
        sort: Boolean = false,
    ): Item =
        field("POST", "/api/quick_add", buildJsonObject {
            put("text", text)
            listId?.let { put("list_id", it) }
            sectionId?.let { put("section_id", it) }
            defaultDueDate?.let { put("default_due_date", it) }
            if (sort) put("sort", true)
        }, "item", Item.serializer())

    /** Queues an AI sort: the item gets split and filed in the background. */
    suspend fun sortItem(id: String): Item =
        field("POST", "/api/items/$id/sort", null, "item", Item.serializer())

    suspend fun item(id: String): ItemDetail = decode(execute("GET", "/api/items/$id", null), ItemDetail.serializer())

    /** Changes item fields; see docs/api.md (`recurrence_text` sets a repeat from text). */
    suspend fun updateItem(id: String, changes: JsonObject): Item =
        field("PATCH", "/api/items/$id", changes, "item", Item.serializer())

    suspend fun deleteItem(id: String) {
        execute("DELETE", "/api/items/$id", null)
    }

    /**
     * Moves an item within its list: into `sectionId` (null for no section),
     * landing before `beforeId` (null for last).
     */
    suspend fun moveItem(id: String, sectionId: String?, beforeId: String?): Item =
        field("POST", "/api/items/$id/move", buildJsonObject {
            put("section_id", sectionId?.let(::JsonPrimitive) ?: JsonNull)
            put("before_id", beforeId?.let(::JsonPrimitive) ?: JsonNull)
        }, "item", Item.serializer())

    /** `status` is todo, in_progress, blocked, done, or next (the user's bubble cycle). */
    suspend fun setStatus(id: String, status: String): Item =
        field("POST", "/api/items/$id/status", buildJsonObject { put("status", status) }, "item", Item.serializer())

    suspend fun addBack(id: String, quantity: Int): Item =
        field("POST", "/api/items/$id/add_back", buildJsonObject { put("quantity", quantity) }, "item", Item.serializer())

    suspend fun addReminder(itemId: String, offsetMinutes: Int): Reminder =
        field(
            "POST",
            "/api/items/$itemId/reminders",
            buildJsonObject { put("offset_minutes", offsetMinutes) },
            "reminder",
            Reminder.serializer(),
        )

    suspend fun deleteReminder(id: String) {
        execute("DELETE", "/api/reminders/$id", null)
    }

    // ---- Views --------------------------------------------------------------

    suspend fun today(): Agenda = decode(execute("GET", "/api/today", null), Agenda.serializer())

    suspend fun upcoming(): Agenda = decode(execute("GET", "/api/upcoming?days=14", null), Agenda.serializer())

    suspend fun assigned(): Agenda = decode(execute("GET", "/api/assigned", null), Agenda.serializer())

    suspend fun search(query: String): Agenda {
        val url = "http://x/api/search".toHttpUrlOrNull()!!.newBuilder().addQueryParameter("q", query).build()
        return decode(execute("GET", "/api/search?" + url.encodedQuery, null), Agenda.serializer())
    }

    // ---- Push ---------------------------------------------------------------

    suspend fun registerDevice(provider: String, token: String, name: String) {
        execute("POST", "/api/devices", buildJsonObject {
            put("provider", provider)
            put("token", token)
            put("name", name)
        })
    }

    suspend fun unregisterDevice(token: String) {
        execute("DELETE", "/api/devices", buildJsonObject { put("token", token) })
    }

    /** Sends a test notification everywhere; returns how many it reached. */
    suspend fun testPush(): Int = field("POST", "/api/devices/test", null, "delivered", Int.serializer())

    // ---- Plumbing -----------------------------------------------------------

    private fun <T> decode(text: String, serializer: KSerializer<T>): T = json.decodeFromString(serializer, text)

    /** Decodes one field of the response object, e.g. "item" of {"item": {...}}. */
    private suspend fun <T> field(method: String, path: String, body: JsonElement?, key: String, serializer: KSerializer<T>): T {
        val element = json.parseToJsonElement(execute(method, path, body)) as JsonObject
        return json.decodeFromJsonElement(serializer, element[key] ?: JsonNull)
    }

    /** Runs a request and returns the response body as text. Errors become ApiException. */
    private suspend fun execute(
        method: String,
        path: String,
        body: JsonElement?,
        authenticated: Boolean = true,
        server: String = store.serverUrl.value,
        bearer: String? = null,
    ): String = withContext(Dispatchers.IO) {
        val requestBody = when {
            body != null -> json.encodeToString(JsonElement.serializer(), body).toRequestBody(jsonType)
            method == "GET" -> null
            method == "DELETE" -> null
            else -> "{}".toRequestBody(jsonType)
        }

        val builder = try {
            Request.Builder().url(server + path)
        } catch (e: IllegalArgumentException) {
            throw ApiException(0, "bad_server", "\"$server\" isn't a server address.")
        }
        builder.header("Accept", "application/json").method(method, requestBody)

        if (authenticated) {
            store.session.value?.let { builder.header("Authorization", "Bearer ${it.accessToken}") }
        }
        bearer?.let { builder.header("Authorization", "Bearer $it") }

        val response = try {
            http.newCall(builder.build()).execute()
        } catch (e: IOException) {
            throw ApiException(0, "network", "Can't reach $server. Check your connection.")
        }

        response.use {
            val text = it.body.string()
            if (!it.isSuccessful) throw toApiException(it.code, text)
            text
        }
    }

    private fun toApiException(status: Int, text: String): ApiException {
        val error = runCatching { json.decodeFromString(ErrorEnvelope.serializer(), text).error }.getOrNull()
        return if (error != null) {
            ApiException(status, error.code, error.message, error.fields ?: emptyMap())
        } else {
            ApiException(status, "http_$status", "The server answered $status")
        }
    }

    /** Refreshes the token pair on a 401 and retries the request once. */
    private inner class RefreshingAuthenticator : Authenticator {
        override fun authenticate(route: Route?, response: Response): Request? {
            val usedToken = response.request.header("Authorization")?.removePrefix("Bearer ") ?: return null
            if (response.priorResponse != null) return null

            val newToken = refreshBlocking(usedToken) ?: return null
            return response.request.newBuilder().header("Authorization", "Bearer $newToken").build()
        }
    }

    /** Refreshes after the socket was refused, which usually means an expired token. */
    suspend fun refreshNow(): Boolean = withContext(Dispatchers.IO) {
        val current = store.session.value ?: return@withContext false
        try {
            refreshBlocking(current.accessToken) != null
        } catch (e: IOException) {
            false
        }
    }

    /**
     * Returns a usable access token after `usedToken` was rejected, or null
     * when the session is over (and clears it). Blocks; the lock makes
     * concurrent 401s share one refresh. Throws IOException when offline and
     * keeps the session when the server has trouble (5xx).
     */
    private fun refreshBlocking(usedToken: String): String? = synchronized(refreshLock) {
        val current = store.session.value ?: return null

        // Another request already refreshed while this one waited.
        if (current.accessToken != usedToken) return current.accessToken

        val body = json.encodeToString(JsonObject.serializer(), buildJsonObject { put("refresh_token", current.refreshToken) })
        val request = Request.Builder()
            .url(store.serverUrl.value + "/api/auth/refresh")
            .header("Accept", "application/json")
            .post(body.toRequestBody(jsonType))
            .build()

        plainHttp.newCall(request).execute().use {
            when {
                it.isSuccessful -> {
                    val tokens = json.decodeFromString(Tokens.serializer(), it.body.string())
                    runBlocking { store.updateTokens(tokens) }
                    tokens.accessToken
                }

                it.code == 401 -> {
                    runBlocking { store.clear() }
                    null
                }

                else -> null
            }
        }
    }
}
