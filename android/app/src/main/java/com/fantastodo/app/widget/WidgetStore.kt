package com.fantastodo.app.widget

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

@Serializable
data class WidgetItem(val id: String, val title: String, val quantity: Int = 1, val due: String? = null, val overdue: Boolean = false)

@Serializable
data class WidgetSection(val listId: String, val name: String, val kind: String, val items: List<WidgetItem>)

/**
 * Which lists each widget shows (picked in WidgetConfigActivity), and the
 * last items it showed, so it still has something to draw offline.
 */
class WidgetStore(context: Context, private val json: Json) {
    private val prefs = context.getSharedPreferences("widgets", Context.MODE_PRIVATE)
    private val sections = ListSerializer(WidgetSection.serializer())

    fun listIds(widgetId: Int): List<String> =
        prefs.getString("lists_$widgetId", null)?.split(',')?.filter { it.isNotBlank() } ?: emptyList()

    fun setListIds(widgetId: Int, ids: List<String>) {
        prefs.edit().putString("lists_$widgetId", ids.joinToString(",")).apply()
    }

    fun cached(widgetId: Int): List<WidgetSection> =
        prefs.getString("cache_$widgetId", null)?.let { runCatching { json.decodeFromString(sections, it) }.getOrNull() } ?: emptyList()

    fun cache(widgetId: Int, value: List<WidgetSection>) {
        prefs.edit().putString("cache_$widgetId", json.encodeToString(sections, value)).apply()
    }

    fun forget(widgetId: Int) {
        prefs.edit().remove("lists_$widgetId").remove("cache_$widgetId").apply()
    }
}
