package com.fantastodo.app.data

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

// JSON shapes from docs/api.md. Field names are converted from snake_case by
// the app's Json instance (JsonNamingStrategy.SnakeCase).

@Serializable
data class Tokens(val accessToken: String, val refreshToken: String)

@Serializable
data class Me(
    val id: String,
    val email: String,
    val displayName: String,
    val timezone: String = "Etc/UTC",
    val statusCycle: String = "todo_done",
    val autoReminderMinutes: Int? = null,
    /** Theme ids (Fantastodo.Themes on the server, ui/theme/Palettes.kt here). */
    val lightTheme: String = "light",
    val darkTheme: String = "dark",
    /** AI sorting is set up (an API key is saved on the server). */
    val aiSort: Boolean = false,
    val today: String = "",
)

@Serializable
data class Providers(
    val password: Boolean = true,
    val google: Boolean = false,
    val oidc: Oidc? = null,
    val registration: Boolean = true,
) {
    @Serializable
    data class Oidc(val name: String)
}

/** A list, with its children when it comes from the tree. */
@Serializable
data class TodoList(
    val id: String,
    val name: String,
    val kind: String = "tasks",
    val color: String? = null,
    val inbox: Boolean = false,
    val collapsed: Boolean = false,
    val parentId: String? = null,
    val ownerId: String? = null,
    val role: String? = null,
    val openCount: Int = 0,
    val children: List<TodoList> = emptyList(),
) {
    val canEdit get() = role == null || role == "owner" || role == "edit"
    val isShopping get() = kind == "shopping"
}

@Serializable
data class ListTree(val lists: List<TodoList>, val shared: List<TodoList>)

@Serializable
data class Section(val id: String, val listId: String, val name: String, val collapsed: Boolean = false)

@Serializable
data class Member(val id: String, val displayName: String, val email: String, val role: String)

@Serializable
data class Item(
    val id: String,
    val listId: String,
    val sectionId: String? = null,
    val title: String,
    val body: String? = null,
    val status: String = "todo",
    val priority: Int = 4,
    val quantity: Int = 1,
    val timesAdded: Int = 1,
    val dueDate: String? = null,
    val dueTime: String? = null,
    val recurrence: JsonObject? = null,
    val recurrenceText: String? = null,
    val recurrenceNeedsReview: Boolean = false,
    val assigneeId: String? = null,
    /** "pending" while an AI sort is queued, "failed" if the last one failed. */
    val aiSort: String? = null,
    val completedAt: String? = null,
    val listName: String? = null,
    val listKind: String? = null,
) {
    val done get() = status == "done"
}

@Serializable
data class ListDetail(
    val list: TodoList,
    val sections: List<Section>,
    val items: List<Item>,
    val members: List<Member>,
)

@Serializable
data class Reminder(
    val id: String,
    val itemId: String,
    val kind: String,
    val offsetMinutes: Int? = null,
    val at: String? = null,
    val fireAt: String? = null,
    val sent: Boolean = false,
)

@Serializable
data class ItemEvent(val id: String, val kind: String, val data: JsonObject = JsonObject(emptyMap()), val user: String? = null, val insertedAt: String)

@Serializable
data class ItemDetail(val item: Item, val reminders: List<Reminder>, val events: List<ItemEvent>)

@Serializable
data class Agenda(val today: String, val items: List<Item>)

/** What the server sends over FCM and UnifiedPush. */
@Serializable
data class PushPayload(val title: String, val body: String? = null, val url: String? = null, val tag: String? = null)
