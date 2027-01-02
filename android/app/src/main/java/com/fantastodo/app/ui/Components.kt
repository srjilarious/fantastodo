package com.fantastodo.app.ui

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.DragIndicator
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedIconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.Item
import com.fantastodo.app.ui.theme.PriorityColors

val STATUSES = listOf("todo" to "To do", "in_progress" to "In progress", "blocked" to "Blocked", "done" to "Done")

/**
 * The round status button: an outline in the priority color, half filled
 * when in progress, a slash when blocked, a check when done. Tap moves it
 * along the user's cycle; long press opens the status (and quantity) picker.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun StatusBubble(item: Item, enabled: Boolean, onClick: () -> Unit, onLongClick: () -> Unit) {
    val color = PriorityColors.of(item.priority)
    val haptics = LocalHapticFeedback.current
    Box(
        modifier = Modifier
            .size(40.dp)
            .semantics { contentDescription = "Status: ${item.status.replace('_', ' ')}" }
            .combinedClickable(
                enabled = enabled,
                onClick = onClick,
                onLongClick = {
                    haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                    onLongClick()
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(22.dp)
                .border(2.dp, color, CircleShape)
                .background(
                    when (item.status) {
                        "done" -> color
                        "in_progress" -> color.copy(alpha = 0.35f)
                        else -> Color.Transparent
                    },
                    CircleShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            when (item.status) {
                "done" -> Icon(Icons.Filled.Check, null, tint = Color.White, modifier = Modifier.size(14.dp))
                "blocked" -> Icon(Icons.Filled.Block, null, tint = color, modifier = Modifier.size(14.dp))
            }
        }
    }
}

/**
 * One item row: an optional drag handle, bubble, title (with quantity), and
 * due date / list name.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ItemRow(
    item: Item,
    canEdit: Boolean,
    showList: Boolean,
    onBubble: () -> Unit,
    onLongPress: () -> Unit,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
    dragHandle: (@Composable () -> Unit)? = null,
) {
    val today = Format.today()
    val due = Format.parseDate(item.dueDate)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .combinedClickable(onClick = onOpen, onLongClick = if (canEdit) onLongPress else null)
            .padding(start = if (dragHandle != null) 0.dp else 4.dp, end = 16.dp, top = 2.dp, bottom = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        dragHandle?.invoke()
        StatusBubble(item, canEdit, onBubble, onLongPress)
        Column(modifier = Modifier.weight(1f).padding(vertical = 6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    item.title,
                    style = MaterialTheme.typography.bodyLarge,
                    textDecoration = if (item.done) TextDecoration.LineThrough else null,
                    color = if (item.done) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (item.quantity > 1) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "×${item.quantity}",
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.primary,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                if (item.aiSort != null) AiSortMark(item.aiSort)
            }
            val dueLabel = Format.due(item.dueDate, item.dueTime, today)
            if (dueLabel != null || (showList && item.listName != null)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (dueLabel != null) {
                        Text(
                            dueLabel,
                            style = MaterialTheme.typography.labelMedium,
                            color = when {
                                due != null && due < today && !item.done -> MaterialTheme.colorScheme.error
                                due == today -> MaterialTheme.colorScheme.primary
                                else -> MaterialTheme.colorScheme.onSurfaceVariant
                            },
                        )
                        if (item.recurrence != null) {
                            Icon(Icons.Filled.Repeat, "Repeats", modifier = Modifier.padding(start = 3.dp).size(12.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (showList && item.listName != null) {
                        Spacer(Modifier.weight(1f))
                        Text(item.listName, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

/**
 * Long-press sheet: pick any status, and in shopping lists the quantity.
 * [onDelete], when given, adds a Delete button (the caller confirms);
 * [onAiSort], an "AI sort" button.
 */
@OptIn(ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun ItemActionsSheet(
    item: Item,
    shopping: Boolean,
    onStatus: (String) -> Unit,
    onQuantity: (Int) -> Unit,
    onOpen: () -> Unit,
    onDismiss: () -> Unit,
    onDelete: (() -> Unit)? = null,
    onAiSort: (() -> Unit)? = null,
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = 24.dp).padding(bottom = 24.dp)) {
            Text(item.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(16.dp))
            if (shopping) {
                Text("Quantity", style = MaterialTheme.typography.labelLarge)
                QuantityStepper(item.quantity, onQuantity)
                Spacer(Modifier.height(16.dp))
            }
            Text("Status", style = MaterialTheme.typography.labelLarge)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                STATUSES.forEach { (value, label) ->
                    FilterChip(selected = item.status == value, onClick = { onStatus(value) }, label = { Text(label) })
                }
            }
            Row(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                if (onDelete != null) {
                    TextButton(
                        onClick = onDelete,
                        colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error),
                    ) {
                        Icon(Icons.Filled.Delete, null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("Delete")
                    }
                }
                Spacer(Modifier.weight(1f))
                if (onAiSort != null) {
                    TextButton(onClick = onAiSort, enabled = item.aiSort != "pending") {
                        Icon(Icons.Filled.AutoFixHigh, null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("AI sort")
                    }
                }
                TextButton(onClick = onOpen) { Text("Open item") }
            }
        }
    }
}

/** − n + with quick picks, for "Milk ×3". */
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun QuantityStepper(quantity: Int, onChange: (Int) -> Unit) {
    var value by remember(quantity) { mutableIntStateOf(quantity) }
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedIconButton(onClick = { if (value > 1) value -= 1 }) { Icon(Icons.Filled.Remove, "Less") }
            Text("$value", style = MaterialTheme.typography.headlineSmall, modifier = Modifier.padding(horizontal = 20.dp))
            OutlinedIconButton(onClick = { if (value < 999) value += 1 }) { Icon(Icons.Filled.Add, "More") }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = { onChange(value) }, enabled = value != quantity) { Text("Set") }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(1, 2, 3, 4, 6, 12).forEach { n ->
                FilterChip(selected = quantity == n, onClick = { onChange(n) }, label = { Text("$n") })
            }
        }
    }
}

/**
 * The quick-add field with a mic button. It wraps onto more lines as it
 * fills, so a long spoken sentence stays readable; Enter still sends.
 * `startWithVoice` starts listening right away (the widget's mic).
 */
@Composable
fun QuickAddField(
    placeholder: String,
    onAdd: (String) -> Unit,
    modifier: Modifier = Modifier,
    startWithVoice: Boolean = false,
    autoFocus: Boolean = true,
    onSort: ((String) -> Unit)? = null,
) {
    var field by remember { mutableStateOf(TextFieldValue("")) }
    // The text before the utterance being heard, so live words replace
    // themselves as the recognizer revises them instead of piling up.
    var beforeSpeech by remember { mutableStateOf("") }
    val focus = remember { FocusRequester() }

    fun joined(head: String, tail: String): String = if (head.isBlank()) tail else "${head.trimEnd()} $tail"
    fun atEnd(text: String) = TextFieldValue(text, selection = TextRange(text.length))

    val voice = rememberVoiceInput(
        onPartial = { heard -> field = atEnd(joined(beforeSpeech, heard)) },
        onFinal = { heard ->
            beforeSpeech = joined(beforeSpeech, heard)
            field = atEnd(beforeSpeech)
        },
    )
    fun toggleVoice() {
        if (!voice.listening) beforeSpeech = field.text
        voice.toggle()
    }

    LaunchedEffect(Unit) {
        if (startWithVoice) toggleVoice() else if (autoFocus) runCatching { focus.requestFocus() }
    }

    fun submit(handler: (String) -> Unit = onAdd) {
        val trimmed = field.text.trim()
        if (trimmed.isNotEmpty()) {
            voice.cancel()
            handler(trimmed)
            field = TextFieldValue("")
            beforeSpeech = ""
        }
    }

    OutlinedTextField(
        value = field,
        onValueChange = { changed ->
            // Typing while the mic is open stops it, so the two don't fight.
            if (changed.text != field.text) voice.cancel()
            field = changed.copy(text = changed.text.replace('\n', ' '))
        },
        placeholder = {
            Text(if (voice.listening) "Listening…" else placeholder, maxLines = 1, overflow = TextOverflow.Ellipsis)
        },
        singleLine = false,
        maxLines = 6,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
        keyboardActions = KeyboardActions(onSend = { submit() }),
        trailingIcon = {
            Row {
                IconButton(onClick = { toggleVoice() }) {
                    if (voice.listening) {
                        Icon(Icons.Filled.Stop, "Stop listening", tint = MaterialTheme.colorScheme.primary)
                    } else {
                        Icon(Icons.Filled.Mic, "Speak")
                    }
                }
                if (onSort != null) {
                    IconButton(onClick = { submit(onSort) }, enabled = field.text.isNotBlank()) {
                        Icon(Icons.Filled.AutoFixHigh, "Add and sort with AI")
                    }
                }
                IconButton(onClick = { submit() }, enabled = field.text.isNotBlank()) {
                    Icon(Icons.AutoMirrored.Filled.Send, "Add")
                }
            }
        },
        modifier = modifier.fillMaxWidth().focusRequester(focus),
    )
}

/** The wand by a row's title: an AI sort is queued (pulsing) or failed (red). */
@Composable
fun AiSortMark(state: String) {
    val failed = state == "failed"
    val pulse = rememberInfiniteTransition(label = "ai-sort")
    val alpha by pulse.animateFloat(
        initialValue = 0.35f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(800), RepeatMode.Reverse),
        label = "ai-sort-alpha",
    )
    Icon(
        Icons.Filled.AutoFixHigh,
        if (failed) "AI sort failed" else "Sorting with AI",
        tint = if (failed) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 6.dp).size(16.dp).alpha(if (failed) 1f else alpha),
    )
}

/** Quick add in a bottom sheet, from the + button. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuickAddSheet(
    placeholder: String,
    hint: String,
    onAdd: (String) -> Unit,
    onDismiss: () -> Unit,
    onSort: ((String) -> Unit)? = null,
) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 16.dp).imePadding()) {
            QuickAddField(placeholder = placeholder, onAdd = onAdd, onSort = onSort)
            Text(
                hint,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 8.dp, start = 4.dp),
            )
        }
    }
}

/** A small grey heading above a group of rows. */
@Composable
fun GroupHeading(
    text: String,
    color: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    trailing: String? = null,
    modifier: Modifier = Modifier,
) {
    Row(modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp)) {
        Text(text, style = MaterialTheme.typography.titleSmall, color = color, fontWeight = FontWeight.SemiBold)
        if (trailing != null) {
            Spacer(Modifier.width(8.dp))
            Text(trailing, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Centered grey text for an empty screen. */
@Composable
fun EmptyState(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().padding(48.dp), contentAlignment = Alignment.Center) {
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
    }
}

/** The grip at the left of a row; [modifier] carries the drag gesture. */
@Composable
fun DragHandle(modifier: Modifier = Modifier) {
    Box(modifier.size(width = 28.dp, height = 40.dp), contentAlignment = Alignment.Center) {
        Icon(
            Icons.Filled.DragIndicator,
            "Drag to move",
            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f),
            modifier = Modifier.size(20.dp),
        )
    }
}
