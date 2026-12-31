package com.fantastodo.app.ui.item

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.text.format.DateFormat
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.ItemDetail
import com.fantastodo.app.data.ItemEvent
import com.fantastodo.app.ui.Format
import com.fantastodo.app.ui.QuantityStepper
import com.fantastodo.app.ui.STATUSES
import com.fantastodo.app.ui.rememberContainer
import com.fantastodo.app.ui.theme.PriorityColors
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonPrimitive
import java.time.LocalDate
import java.time.LocalTime
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter

private val REMINDER_PRESETS = listOf(0, 10, 30, 60, 120, 1440)

/** Everything about one item, edited in place. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun ItemScreen(itemId: String, onBack: () -> Unit) {
    val container = rememberContainer()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }

    var detail by remember { mutableStateOf<ItemDetail?>(null) }
    var reloads by remember { mutableIntStateOf(0) }
    var title by remember { mutableStateOf("") }
    var body by remember { mutableStateOf("") }
    var repeatText by remember { mutableStateOf("") }
    var confirmDelete by remember { mutableStateOf(false) }

    LaunchedEffect(itemId, reloads) {
        try {
            val loaded = container.api.item(itemId)
            if (detail == null || detail?.item?.title != loaded.item.title) title = loaded.item.title
            if (detail == null || detail?.item?.body != loaded.item.body) body = loaded.item.body.orEmpty()
            detail = loaded
        } catch (e: ApiException) {
            if (e.status == 404) onBack() else snackbar.showSnackbar(e.displayMessage())
        }
    }

    fun mutate(block: suspend () -> Unit) {
        scope.launch {
            try {
                block()
                container.changed()
                reloads++
            } catch (e: ApiException) {
                snackbar.showSnackbar(e.displayMessage())
            }
        }
    }

    fun update(vararg changes: Pair<String, JsonElement>) = mutate {
        container.api.updateItem(itemId, buildJsonObject { changes.forEach { (key, value) -> put(key, value) } })
    }

    val current = detail
    val item = current?.item

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(item?.listName ?: "") },
                navigationIcon = {
                    IconButton(onClick = {
                        // Leaving saves the title and notes.
                        if (item != null && (title.trim() != item.title || body != item.body.orEmpty()) && title.isNotBlank()) {
                            update("title" to JsonPrimitive(title.trim()), "body" to JsonPrimitive(body))
                        }
                        onBack()
                    }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
                },
                actions = {
                    IconButton(onClick = { confirmDelete = true }) { Icon(Icons.Filled.Delete, "Delete") }
                },
            )
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        if (item == null) return@Scaffold
        val dueDate = Format.parseDate(item.dueDate)
        val dueTime = Format.parseTime(item.dueTime)

        Column(
            Modifier
                .padding(padding)
                .imePadding()
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            OutlinedTextField(
                value = title,
                onValueChange = { title = it },
                textStyle = MaterialTheme.typography.titleLarge,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = {
                    if (title.isNotBlank()) update("title" to JsonPrimitive(title.trim()))
                }),
                modifier = Modifier.fillMaxWidth(),
            )

            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                STATUSES.forEach { (value, label) ->
                    FilterChip(
                        selected = item.status == value,
                        onClick = { mutate { container.api.setStatus(itemId, value) } },
                        label = { Text(label) },
                    )
                }
            }

            if (item.listKind == "shopping") {
                Label("Quantity")
                QuantityStepper(item.quantity) { update("quantity" to JsonPrimitive(it)) }
            }

            Label("Due")
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                AssistChip(
                    onClick = {
                        val start = dueDate ?: Format.today()
                        DatePickerDialog(context, { _, y, m, d ->
                            update("due_date" to JsonPrimitive(LocalDate.of(y, m + 1, d).toString()))
                        }, start.year, start.monthValue - 1, start.dayOfMonth).show()
                    },
                    label = { Text(dueDate?.let { Format.day(it) } ?: "Pick a date") },
                )
                AssistChip(
                    onClick = {
                        val start = dueTime ?: LocalTime.of(9, 0)
                        TimePickerDialog(context, { _, h, min ->
                            val time = "%02d:%02d".format(h, min)
                            if (dueDate == null) {
                                update("due_date" to JsonPrimitive(Format.today().toString()), "due_time" to JsonPrimitive(time))
                            } else {
                                update("due_time" to JsonPrimitive(time))
                            }
                        }, start.hour, start.minute, DateFormat.is24HourFormat(context)).show()
                    },
                    label = { Text(dueTime?.let(Format::time) ?: "Time") },
                )
                val today = Format.today()
                listOf("Today" to today, "Tomorrow" to today.plusDays(1), "Next week" to today.plusDays(7)).forEach { (label, date) ->
                    FilterChip(selected = dueDate == date, onClick = { update("due_date" to JsonPrimitive(date.toString())) }, label = { Text(label) })
                }
                if (dueDate != null) {
                    TextButton(onClick = { update("due_date" to JsonNull, "due_time" to JsonNull) }) { Text("No date") }
                } else if (dueTime != null) {
                    TextButton(onClick = { update("due_time" to JsonNull) }) { Text("No time") }
                }
            }

            Label("Priority")
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                (1..4).forEach { p ->
                    FilterChip(
                        selected = item.priority == p,
                        onClick = { update("priority" to JsonPrimitive(p)) },
                        label = { Text("P$p", color = if (p < 4) PriorityColors.of(p) else MaterialTheme.colorScheme.onSurface) },
                    )
                }
            }

            Label("Repeat")
            if (item.recurrence != null) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Repeat, null, modifier = Modifier.size(18.dp))
                    Text(item.recurrenceText ?: "Repeats", modifier = Modifier.padding(start = 8.dp).weight(1f))
                    TextButton(onClick = { update("recurrence" to JsonNull) }) { Text("Stop") }
                }
            } else if (item.recurrenceNeedsReview) {
                Text(
                    "Todoist's repeat couldn't be converted. Type it again below.",
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
            OutlinedTextField(
                value = repeatText,
                onValueChange = { repeatText = it },
                placeholder = { Text(if (item.recurrence == null) "e.g. every mon, thu at 9am" else "Change: e.g. every other fri") },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = {
                    if (repeatText.isNotBlank()) {
                        val text = repeatText.trim()
                        repeatText = ""
                        update("recurrence_text" to JsonPrimitive(text))
                    }
                }),
                modifier = Modifier.fillMaxWidth(),
            )

            Label("Reminders")
            current.reminders.forEach { reminder ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Notifications, null, modifier = Modifier.size(18.dp))
                    Column(Modifier.padding(start = 8.dp).weight(1f)) {
                        Text(
                            when {
                                reminder.offsetMinutes != null -> Format.reminderOffset(reminder.offsetMinutes)
                                else -> reminder.at?.let(::localDateTime) ?: "Reminder"
                            },
                        )
                        reminder.fireAt?.let {
                            Text(
                                (if (reminder.sent) "Sent " else "") + localDateTime(it),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                    IconButton(onClick = { mutate { container.api.deleteReminder(reminder.id) } }) { Icon(Icons.Filled.Close, "Remove") }
                }
            }
            if (dueDate == null) {
                Text("Set a due date to add reminders.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            } else {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    REMINDER_PRESETS.filter { preset -> current.reminders.none { it.offsetMinutes == preset } }.forEach { minutes ->
                        AssistChip(
                            onClick = { mutate { container.api.addReminder(itemId, minutes) } },
                            label = { Text(if (minutes == 0) "At due time" else Format.reminderOffset(minutes)) },
                        )
                    }
                }
            }

            Label("Notes")
            OutlinedTextField(
                value = body,
                onValueChange = { body = it },
                placeholder = { Text("Markdown supported") },
                minLines = 4,
                modifier = Modifier.fillMaxWidth(),
            )
            if (body != item.body.orEmpty()) {
                TextButton(onClick = { update("body" to JsonPrimitive(body)) }, modifier = Modifier.align(Alignment.End)) { Text("Save notes") }
            }

            HorizontalDivider()
            Label("History")
            current.events.forEach { event ->
                Text(
                    describe(event),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Spacer(Modifier.height(32.dp))
        }
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Delete this item?") },
            text = { Text("It and its history are removed for everyone who can see the list.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    scope.launch {
                        try {
                            container.api.deleteItem(itemId)
                            container.changed()
                            onBack()
                        } catch (e: ApiException) {
                            snackbar.showSnackbar(e.displayMessage())
                        }
                    }
                }) { Text("Delete") }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun Label(text: String) {
    Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

private val stampFormat = DateTimeFormatter.ofPattern("MMM d, h:mm a")

private fun localDateTime(iso: String): String =
    runCatching { OffsetDateTime.parse(iso).atZoneSameInstant(Format.zone).format(stampFormat) }.getOrDefault(iso)

private fun describe(event: ItemEvent): String {
    fun data(key: String) = event.data[key]?.jsonPrimitive?.contentOrNull
    val what = when (event.kind) {
        "created" -> "Created"
        "status" -> "Status ${data("from")?.replace('_', ' ')} → ${data("to")?.replace('_', ' ')}"
        "completed" -> "Completed" + (data("next_due_date")?.let { "; next due $it" } ?: "")
        "moved" -> "Moved"
        "readded" -> "Added back" + (data("quantity")?.let { " ×$it" } ?: "")
        "assigned" -> data("assignee")?.let { "Assigned to $it" } ?: "Unassigned"
        "ai_sort" -> if (data("state") == "failed") "AI sort failed" + (data("reason")?.let { ": $it" } ?: "") else "Queued for AI sorting"
        else -> "Edited"
    }
    val who = event.user?.let { " · $it" } ?: ""
    return "${localDateTime(event.insertedAt)}  $what$who"
}
