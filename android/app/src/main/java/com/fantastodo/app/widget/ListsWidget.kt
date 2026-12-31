package com.fantastodo.app.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.GlanceTheme
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.currentState
import androidx.glance.appwidget.state.updateAppWidgetState
import androidx.glance.state.PreferencesGlanceStateDefinition
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.stringPreferencesKey
import kotlinx.serialization.builtins.ListSerializer
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import com.fantastodo.app.FantastodoApplication
import com.fantastodo.app.MainActivity
import com.fantastodo.app.QuickAddActivity
import com.fantastodo.app.R
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.push.DeepLink
import com.fantastodo.app.ui.Format

/** One row of the widget's scrolling column. */
private sealed interface Row_ {
    val key: Long

    data class Heading(val section: WidgetSection) : Row_ {
        override val key = ("h" + section.listId).hashCode().toLong()
    }

    data class Entry(val item: WidgetItem, val listId: String) : Row_ {
        override val key = item.id.hashCode().toLong()
    }

    data class Empty(val listId: String) : Row_ {
        override val key = ("e$listId").hashCode().toLong()
    }
}

/**
 * Home screen widget showing the open items of the lists picked for it.
 * Tap a bubble to finish an item, a list name to open it, + or the mic to
 * quick add to the first list, or the wand (with AI sorting set up) to speak
 * a capture that AI splits and files.
 */
class ListsWidget : GlanceAppWidget() {
    // The items live in Glance's per-widget state: refresh() writes them and
    // redraws. (Data loaded in provideGlance alone goes stale, because an
    // update during a running session only recomposes.)
    override val stateDefinition = PreferencesGlanceStateDefinition

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val container = (context.applicationContext as FantastodoApplication).container
        val widgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)

        provideContent {
            // The session loads its Glance state once, when it starts, so
            // state written before this point never shows. Reload once the
            // session is composing: update() then reaches it and redraws.
            LaunchedEffect(Unit) { runCatching { refresh(context, id) } }

            // Signed in or not comes straight from the session store, never
            // from the saved widget state, which can lag behind a sign-in.
            val session by container.store.session.collectAsState()
            val signedIn = session != null
            val prefs = currentState<Preferences>()
            val sections = prefs[SECTIONS]
                ?.let { runCatching { container.json.decodeFromString(sectionsSerializer, it) }.getOrNull() }
                ?: emptyList()

            GlanceTheme {
                if (!signedIn) {
                    Message("Sign in to Fantastodo", context)
                } else {
                    Content(context, widgetId, sections, aiSort = session?.me?.aiSort == true)
                }
            }
        }
    }

    companion object {
        private val SECTIONS = stringPreferencesKey("sections")
        private val sectionsSerializer = ListSerializer(WidgetSection.serializer())

        /** Reloads every Fantastodo widget from the server. */
        suspend fun refreshAll(context: Context) {
            GlanceAppWidgetManager(context).getGlanceIds(ListsWidget::class.java).forEach { refresh(context, it) }
        }

        suspend fun refresh(context: Context, id: GlanceId) {
            writeState(context, id)
            ListsWidget().update(context, id)
        }

        private suspend fun writeState(context: Context, id: GlanceId) {
            val container = (context.applicationContext as FantastodoApplication).container
            val widgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
            val store = WidgetStore(context, container.json)
            val signedIn = container.store.session.value != null
            val sections = if (signedIn) load(context, widgetId, store) else emptyList()

            updateAppWidgetState(context, PreferencesGlanceStateDefinition, id) { prefs ->
                prefs.toMutablePreferences().apply {
                    this[SECTIONS] = container.json.encodeToString(sectionsSerializer, sections)
                }
            }
        }

        private suspend fun load(context: Context, widgetId: Int, store: WidgetStore): List<WidgetSection> {
            val container = (context.applicationContext as FantastodoApplication).container
            return try {
                var ids = store.listIds(widgetId)
                if (ids.isEmpty()) {
                    ids = listOfNotNull(container.api.lists().lists.firstOrNull { it.inbox }?.id)
                }
                val today = Format.today()
                val loaded = ids.mapNotNull { listId ->
                    try {
                        val detail = container.api.list(listId)
                        WidgetSection(
                            listId = detail.list.id,
                            name = detail.list.name,
                            kind = detail.list.kind,
                            items = detail.items.filter { !it.done }.map { item ->
                                val due = Format.parseDate(item.dueDate)
                                WidgetItem(
                                    id = item.id,
                                    title = item.title,
                                    quantity = item.quantity,
                                    due = Format.due(item.dueDate, item.dueTime, today),
                                    overdue = due != null && due < today,
                                )
                            },
                        )
                    } catch (e: ApiException) {
                        if (e.status == 404) null else throw e
                    }
                }
                store.cache(widgetId, loaded)
                loaded
            } catch (e: ApiException) {
                store.cached(widgetId)
            }
        }
    }

    @Composable
    private fun Content(context: Context, widgetId: Int, sections: List<WidgetSection>, aiSort: Boolean) {
        val first = sections.firstOrNull()
        val rows = sections.flatMap { section ->
            listOf<Row_>(Row_.Heading(section)) +
                section.items.map { Row_.Entry(it, section.listId) }.ifEmpty { listOf(Row_.Empty(section.listId)) }
        }

        Column(
            modifier = GlanceModifier
                .fillMaxSize()
                .background(GlanceTheme.colors.widgetBackground)
                .cornerRadius(20.dp)
                .padding(horizontal = 12.dp, vertical = 8.dp),
        ) {
            Row(modifier = GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (sections.size == 1) first!!.name else "Fantastodo",
                    style = TextStyle(color = GlanceTheme.colors.onSurface, fontWeight = FontWeight.Bold, fontSize = 16.sp),
                    modifier = GlanceModifier.defaultWeight().clickable(actionStartActivity(openIntent(context, first?.listId))),
                )
                if (aiSort) {
                    // Speak into the Inbox, then AI splits and files it.
                    Image(
                        provider = ImageProvider(R.drawable.ic_wand),
                        contentDescription = "Speak, then sort with AI",
                        colorFilter = ColorFilter.tint(GlanceTheme.colors.primary),
                        modifier = GlanceModifier.size(36.dp).padding(6.dp)
                            .clickable(actionStartActivity(QuickAddActivity.intent(context, null, null, voice = true, sort = true))),
                    )
                }
                Image(
                    provider = ImageProvider(R.drawable.ic_mic),
                    contentDescription = "Speak an item",
                    colorFilter = ColorFilter.tint(GlanceTheme.colors.primary),
                    modifier = GlanceModifier.size(36.dp).padding(6.dp)
                        .clickable(actionStartActivity(QuickAddActivity.intent(context, first?.listId, first?.name, voice = true))),
                )
                Image(
                    provider = ImageProvider(R.drawable.ic_add),
                    contentDescription = "Add an item",
                    colorFilter = ColorFilter.tint(GlanceTheme.colors.primary),
                    modifier = GlanceModifier.size(36.dp).padding(6.dp)
                        .clickable(actionStartActivity(QuickAddActivity.intent(context, first?.listId, first?.name, voice = false))),
                )
                Image(
                    provider = ImageProvider(R.drawable.ic_settings),
                    contentDescription = "Choose lists",
                    colorFilter = ColorFilter.tint(GlanceTheme.colors.onSurfaceVariant),
                    modifier = GlanceModifier.size(36.dp).padding(8.dp)
                        .clickable(actionStartActivity(WidgetConfigActivity.intent(context, widgetId))),
                )
            }

            LazyColumn(modifier = GlanceModifier.fillMaxSize()) {
                items(rows, itemId = { it.key }) { row ->
                    when (row) {
                        is Row_.Heading -> if (sections.size > 1) {
                            Text(
                                row.section.name + if (row.section.items.isNotEmpty()) "  ${row.section.items.size}" else "",
                                style = TextStyle(color = GlanceTheme.colors.primary, fontWeight = FontWeight.Medium, fontSize = 13.sp),
                                modifier = GlanceModifier.fillMaxWidth().padding(top = 8.dp, bottom = 2.dp)
                                    .clickable(actionStartActivity(openIntent(context, row.section.listId))),
                            )
                        } else {
                            Spacer(GlanceModifier.size(4.dp))
                        }

                        is Row_.Empty -> Text(
                            "All done",
                            style = TextStyle(color = GlanceTheme.colors.onSurfaceVariant, fontSize = 13.sp),
                            modifier = GlanceModifier.padding(vertical = 4.dp),
                        )

                        is Row_.Entry -> ItemLine(context, row.item, row.listId)
                    }
                }
            }
        }
    }

    @Composable
    private fun ItemLine(context: Context, item: WidgetItem, listId: String) {
        Row(modifier = GlanceModifier.fillMaxWidth().padding(vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
            Image(
                provider = ImageProvider(R.drawable.ic_circle),
                contentDescription = "Done",
                colorFilter = ColorFilter.tint(GlanceTheme.colors.onSurfaceVariant),
                modifier = GlanceModifier.size(28.dp).padding(4.dp)
                    .clickable(actionRunCallback<CompleteItemAction>(actionParametersOf(CompleteItemAction.itemId to item.id))),
            )
            Spacer(GlanceModifier.width(6.dp))
            Column(
                modifier = GlanceModifier.defaultWeight()
                    .clickable(actionStartActivity(DeepLink.intent(context, DeepLink(listId, item.id)))),
            ) {
                Text(
                    item.title + if (item.quantity > 1) "  ×${item.quantity}" else "",
                    style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 14.sp),
                    maxLines = 2,
                )
                item.due?.let {
                    Text(
                        it,
                        style = TextStyle(
                            color = if (item.overdue) GlanceTheme.colors.error else GlanceTheme.colors.onSurfaceVariant,
                            fontSize = 12.sp,
                        ),
                    )
                }
            }
        }
    }

    @Composable
    private fun Message(text: String, context: Context) {
        Column(
            modifier = GlanceModifier.fillMaxSize().background(GlanceTheme.colors.widgetBackground).cornerRadius(20.dp)
                .padding(16.dp).clickable(actionStartActivity(MainActivity::class.java.let { android.content.Intent(context, it) })),
            verticalAlignment = Alignment.CenterVertically,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(text, style = TextStyle(color = GlanceTheme.colors.onSurface, fontSize = 14.sp))
        }
    }

    private fun openIntent(context: Context, listId: String?) =
        if (listId == null) android.content.Intent(context, MainActivity::class.java) else DeepLink.intent(context, DeepLink(listId))
}

/** Marks an item done from the widget, then redraws it. */
class CompleteItemAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        val id = parameters[itemId] ?: return
        val container = (context.applicationContext as FantastodoApplication).container
        runCatching { container.api.setStatus(id, "done") }
        container.changed()
        ListsWidget.refresh(context, glanceId)
    }

    companion object {
        val itemId = ActionParameters.Key<String>("item_id")
    }
}

class ListsWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = ListsWidget()

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        val container = (context.applicationContext as FantastodoApplication).container
        val store = WidgetStore(context, container.json)
        appWidgetIds.forEach(store::forget)
    }
}
