package com.fantastodo.app.widget

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.GlanceAppWidgetManager
import com.fantastodo.app.FantastodoApplication
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.TodoList
import com.fantastodo.app.ui.listIcon
import com.fantastodo.app.ui.theme.FantastodoTheme
import kotlinx.coroutines.launch

/** Picks which lists a widget shows, in the order tapped. */
class WidgetConfigActivity : ComponentActivity() {
    @OptIn(ExperimentalMaterial3Api::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()

        val widgetId = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        setResult(RESULT_CANCELED, result)
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }

        val container = (application as FantastodoApplication).container
        val store = WidgetStore(this, container.json)

        setContent {
            FantastodoTheme {
                val scope = rememberCoroutineScope()
                var lists by remember { mutableStateOf<List<Pair<TodoList, Int>>?>(null) }
                var error by remember { mutableStateOf<String?>(null) }
                val picked = remember { mutableStateListOf<String>().apply { addAll(store.listIds(widgetId)) } }

                LaunchedEffect(Unit) {
                    if (container.store.session.value == null) {
                        error = "Sign in to Fantastodo first, then add the widget."
                        return@LaunchedEffect
                    }
                    try {
                        val tree = container.api.lists()
                        lists = flatten(tree.lists, 0) + flatten(tree.shared, 0)
                    } catch (e: ApiException) {
                        error = e.displayMessage()
                    }
                }

                Scaffold(topBar = { TopAppBar(title = { Text("Lists to show") }) }) { padding ->
                    LazyColumn(Modifier.padding(padding).fillMaxSize()) {
                        error?.let { item { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(16.dp)) } }
                        items(lists.orEmpty(), key = { it.first.id }) { (list, depth) ->
                            val checked = list.id in picked
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .clickable { if (checked) picked.remove(list.id) else picked.add(list.id) }
                                    .padding(start = 8.dp + (depth * 20).dp, end = 16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Checkbox(checked = checked, onCheckedChange = { if (it) picked.add(list.id) else picked.remove(list.id) })
                                Icon(listIcon(list), null, modifier = Modifier.padding(end = 12.dp))
                                Text(list.name, modifier = Modifier.weight(1f))
                                if (checked && picked.size > 1) Text("${picked.indexOf(list.id) + 1}", color = MaterialTheme.colorScheme.primary)
                            }
                        }
                        item {
                            Button(
                                onClick = {
                                    store.setListIds(widgetId, picked.toList())
                                    scope.launch {
                                        val glanceId = GlanceAppWidgetManager(this@WidgetConfigActivity).getGlanceIdBy(widgetId)
                                        ListsWidget.refresh(this@WidgetConfigActivity, glanceId)
                                        setResult(RESULT_OK, result)
                                        finish()
                                    }
                                },
                                enabled = picked.isNotEmpty(),
                                modifier = Modifier.fillMaxWidth().padding(16.dp),
                            ) { Text("Show ${picked.size} list${if (picked.size == 1) "" else "s"}") }
                        }
                    }
                }
            }
        }
    }

    companion object {
        /**
         * Opens the list picker for a widget that's already placed (the
         * widget's gear), since not every launcher offers "reconfigure".
         * The data URI keeps each widget's PendingIntent distinct.
         */
        fun intent(context: Context, widgetId: Int): Intent =
            Intent(context, WidgetConfigActivity::class.java)
                .setData(Uri.parse("fantastodo-widget://configure/$widgetId"))
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
    }

    private fun flatten(lists: List<TodoList>, depth: Int): List<Pair<TodoList, Int>> =
        lists.flatMap { listOf(it to depth) + flatten(it.children, depth + 1) }
}
