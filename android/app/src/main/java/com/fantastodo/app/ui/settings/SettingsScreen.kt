package com.fantastodo.app.ui.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.ui.Format
import com.fantastodo.app.ui.MenuButton
import com.fantastodo.app.ui.rememberContainer
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(openDrawer: () -> Unit) {
    val container = rememberContainer()
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    val session by container.store.session.collectAsState()
    val server by container.store.serverUrl.collectAsState()
    val push by container.push.status.collectAsState()
    val me = session?.me ?: return
    val pending = remember(session) { container.quickAddQueue.pending().size }

    fun updateMe(key: String, value: JsonElement) {
        scope.launch {
            try {
                container.store.updateMe(container.api.updateMe(buildJsonObject { put(key, value) }))
            } catch (e: ApiException) {
                snackbar.showSnackbar(e.displayMessage())
            }
        }
    }

    Scaffold(
        topBar = { TopAppBar(title = { Text("Settings") }, navigationIcon = { MenuButton(openDrawer) }) },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(me.displayName, style = MaterialTheme.typography.titleLarge)
            Text("${me.email}\n$server\nTimezone: ${me.timezone}", color = MaterialTheme.colorScheme.onSurfaceVariant)

            HorizontalDivider()
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("In progress step")
                    Text(
                        "Tapping the bubble goes to do → in progress → done, instead of straight to done.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Switch(
                    checked = me.statusCycle == "todo_progress_done",
                    onCheckedChange = { on -> updateMe("status_cycle", JsonPrimitive(if (on) "todo_progress_done" else "todo_done")) },
                )
            }

            Text("Automatic reminder for items with a due time")
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilterChip(selected = me.autoReminderMinutes == null, onClick = { updateMe("auto_reminder_minutes", JsonNull) }, label = { Text("Off") })
                listOf(0, 10, 30, 60).forEach { minutes ->
                    FilterChip(
                        selected = me.autoReminderMinutes == minutes,
                        onClick = { updateMe("auto_reminder_minutes", JsonPrimitive(minutes)) },
                        label = { Text(if (minutes == 0) "At due time" else Format.reminderOffset(minutes)) },
                    )
                }
            }

            HorizontalDivider()
            Text("AI sorting", style = MaterialTheme.typography.titleMedium)
            Text(
                if (me.aiSort) {
                    "On. Use the wand when adding (or on the widget), or long press an item and choose AI sort."
                } else {
                    "Off. Add a Claude or OpenAI API key under Settings on the website to turn it on."
                },
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )

            HorizontalDivider()
            Text("Notifications", style = MaterialTheme.typography.titleMedium)
            Text(
                when {
                    push.problem != null -> push.problem!!
                    push.registered -> "On, through ${if (push.provider == "fcm") "Firebase" else "UnifiedPush"}."
                    else -> "Setting up…"
                },
                color = if (push.problem != null) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { container.push.start() }) { Text("Retry setup") }
                OutlinedButton(onClick = {
                    scope.launch {
                        val message = try {
                            val count = container.api.testPush()
                            if (count == 0) "Nothing received it. Check the push setup." else "Sent to $count device(s)."
                        } catch (e: ApiException) {
                            e.displayMessage()
                        }
                        snackbar.showSnackbar(message)
                    }
                }) { Text("Send a test") }
            }

            if (pending > 0) {
                HorizontalDivider()
                Text("$pending quick add(s) waiting for a connection.")
                OutlinedButton(onClick = { container.quickAddQueue.schedule() }) { Text("Try now") }
            }

            HorizontalDivider()
            Button(onClick = { scope.launch { container.signOut() } }) { Text("Sign out") }
        }
    }
}
