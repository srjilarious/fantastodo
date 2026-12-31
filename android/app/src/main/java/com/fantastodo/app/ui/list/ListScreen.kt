package com.fantastodo.app.ui.list

import androidx.compose.foundation.ExperimentalFoundationApi
import com.fantastodo.app.ui.DragHandle
import com.fantastodo.app.data.Section
import androidx.compose.ui.zIndex
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.material3.Surface
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.layout.Box
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AddCircleOutline
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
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
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.Item
import com.fantastodo.app.data.ListDetail
import com.fantastodo.app.data.quickAdd
import com.fantastodo.app.ui.EmptyState
import com.fantastodo.app.ui.GroupHeading
import com.fantastodo.app.ui.ItemActionsSheet
import com.fantastodo.app.ui.ItemRow
import com.fantastodo.app.ui.MenuButton
import com.fantastodo.app.ui.QuantityStepper
import com.fantastodo.app.ui.QuickAddSheet
import com.fantastodo.app.ui.rememberContainer
import kotlinx.coroutines.launch

/**
 * One list: its items by section. Shopping lists hide bought items and
 * show them under Past items, most often bought first, to add back.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ListScreen(listId: String, openDrawer: () -> Unit, openItem: (String) -> Unit) {
    val container = rememberContainer()
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }

    var detail by remember { mutableStateOf<ListDetail?>(null) }
    var reloads by remember { mutableIntStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    var showDone by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var addingSection by remember { mutableStateOf(false) }
    var actionsFor by remember { mutableStateOf<Item?>(null) }
    var pastQuantityFor by remember { mutableStateOf<Item?>(null) }
    var pastQuery by remember { mutableStateOf("") }
    var deleting by remember { mutableStateOf<Item?>(null) }
    var deletingSection by remember { mutableStateOf<Section?>(null) }
    // While dragging (and until the server answers), the order on screen.
    var dragRows by remember { mutableStateOf<List<ListRow>?>(null) }
    val listState = rememberLazyListState()

    LaunchedEffect(listId, reloads) {
        try {
            detail = container.api.list(listId)
        } catch (e: ApiException) {
            snackbar.showSnackbar(e.displayMessage())
        }
        refreshing = false
    }

    // Live updates from the server (other devices, people sharing the list).
    DisposableEffect(listId) {
        val topic = "list:$listId"
        container.socket.join(topic)
        onDispose { container.socket.leave(topic) }
    }
    LaunchedEffect(listId) { container.socket.messagesFor("list:$listId").collect { reloads++ } }
    LaunchedEffect(listId) { container.listsChanged.collect { reloads++ } }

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

    val current = detail
    val list = current?.list
    val shopping = list?.isShopping == true
    val canEdit = list?.canEdit == true
    val session by container.store.session.collectAsState()
    val aiSort = session?.me?.aiSort == true

    val visible = current?.items.orEmpty().filter { item ->
        when {
            shopping -> !item.done
            list?.kind == "notes" -> true
            else -> showDone || !item.done
        }
    }
    val baseRows = remember(current, visible) { current?.let { buildRows(it, visible) }.orEmpty() }
    val rows = dragRows ?: baseRows

    val reorder = rememberReorderState(
        listState = listState,
        canTarget = { key -> (dragRows ?: baseRows).any { it.key == key } },
        onMove = { from, to ->
            val order = (dragRows ?: baseRows).toMutableList()
            val fromIndex = order.indexOfFirst { it.key == from }
            val toIndex = order.indexOfFirst { it.key == to }
            if (fromIndex >= 0 && toIndex >= 0) {
                order.add(toIndex, order.removeAt(fromIndex))
                dragRows = order
            }
        },
        onDrop = { key ->
            val order = dragRows
            val index = order?.indexOfFirst { it.key == key } ?: -1
            val moved = (order?.getOrNull(index) as? ListRow.Entry)?.item
            if (order == null || moved == null || order.map { it.key } == baseRows.map { it.key }) {
                dragRows = null
            } else {
                val sectionId = order.subList(0, index).filterIsInstance<ListRow.Heading>().lastOrNull()?.section?.id
                val beforeId = (order.getOrNull(index + 1) as? ListRow.Entry)?.item?.id
                scope.launch {
                    try {
                        container.api.moveItem(moved.id, sectionId, beforeId)
                        detail = container.api.list(listId)
                        container.changed()
                    } catch (e: ApiException) {
                        snackbar.showSnackbar(e.displayMessage())
                    } finally {
                        dragRows = null
                    }
                }
            }
        },
    )

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(list?.name ?: "", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = { MenuButton(openDrawer) },
                actions = {
                    IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, "More") }
                    DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                        if (!shopping && list?.kind != "notes") {
                            DropdownMenuItem(
                                text = { Text(if (showDone) "Hide done" else "Show done") },
                                onClick = { showDone = !showDone; menu = false },
                            )
                        }
                        if (canEdit) {
                            DropdownMenuItem(
                                text = { Text("Add section") },
                                onClick = { menu = false; addingSection = true },
                            )
                        }
                        if (list?.kind == "checklist" && canEdit) {
                            DropdownMenuItem(
                                text = { Text("Reset checklist") },
                                onClick = { menu = false; mutate { container.api.resetList(listId) } },
                            )
                        }
                    }
                },
            )
        },
        floatingActionButton = {
            if (canEdit) {
                FloatingActionButton(onClick = { adding = true }) { Icon(Icons.Filled.Add, "Add") }
            }
        },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = { refreshing = true; reloads++ },
            modifier = Modifier.padding(padding).fillMaxSize(),
        ) {
            if (current == null) return@PullToRefreshBox

            val past = if (shopping) {
                current.items
                    .filter { it.done && (pastQuery.isBlank() || it.title.contains(pastQuery.trim(), ignoreCase = true)) }
                    .sortedWith(compareByDescending<Item> { it.timesAdded }.thenByDescending { it.completedAt ?: "" })
            } else {
                emptyList()
            }

            LazyColumn(state = listState, contentPadding = PaddingValues(bottom = 96.dp), modifier = Modifier.fillMaxSize()) {
                items(rows, key = { it.key }) { row ->
                    when (row) {
                        is ListRow.Heading -> SectionHeading(
                            row = row,
                            canEdit = canEdit,
                            onDelete = { deletingSection = row.section },
                            modifier = Modifier.animateItem(),
                        )
                        is ListRow.Entry -> {
                            val item = row.item
                            val dragging = reorder.draggingKey == row.key
                            val elevation by animateDpAsState(if (dragging) 8.dp else 0.dp, label = "drag-elevation")
                            Surface(
                                color = if (dragging) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface,
                                shadowElevation = elevation,
                                modifier = if (dragging) {
                                    Modifier.zIndex(1f).graphicsLayer { translationY = reorder.draggingOffset }
                                } else {
                                    Modifier.animateItem()
                                },
                            ) {
                                ItemRow(
                                    item = item,
                                    canEdit = canEdit,
                                    showList = false,
                                    onBubble = { mutate { container.api.setStatus(item.id, "next") } },
                                    onLongPress = { actionsFor = item },
                                    onOpen = { openItem(item.id) },
                                    dragHandle = if (canEdit) {
                                        { DragHandle(Modifier.reorderHandle(reorder, row.key)) }
                                    } else {
                                        null
                                    },
                                )
                            }
                        }
                    }
                }

                if (visible.isEmpty() && !shopping) {
                    item { EmptyState(if (canEdit) "Nothing here. Tap + to add." else "Nothing here.") }
                }

                if (shopping) {
                    if (visible.isEmpty()) item { EmptyState("The list is empty.") }
                    item(key = "past-heading") { GroupHeading("Past items", trailing = "${current.items.count { it.done }}") }
                    item(key = "past-search") {
                        OutlinedTextField(
                            value = pastQuery,
                            onValueChange = { pastQuery = it },
                            placeholder = { Text("Find a past item") },
                            leadingIcon = { Icon(Icons.Filled.Search, null) },
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
                        )
                    }
                    items(past, key = { "past-" + it.id }) { item ->
                        PastItemRow(
                            item = item,
                            enabled = canEdit,
                            onAdd = { mutate { container.api.addBack(item.id, 1) } },
                            onLongPress = { pastQuantityFor = item },
                        )
                    }
                }
            }
        }
    }

    if (adding && list != null) {
        QuickAddSheet(
            placeholder = if (shopping) "Add to ${list.name}, e.g. Milk x3" else "Add to ${list.name}",
            hint = if (shopping) "\"x3\" sets the quantity. Past items come back instead of duplicating."
            else "Try \"Pay rent every 1st at 9am p1\" or \"Call Joe tomorrow #work\".",
            onAdd = { text ->
                scope.launch {
                    val result = container.quickAdd(text, listId)
                    result.message?.let { snackbar.showSnackbar(it) }
                    reloads++
                }
            },
            onDismiss = { adding = false },
            onSort = if (aiSort) {
                { text ->
                    scope.launch {
                        container.quickAdd(text, listId, sort = true).message?.let { snackbar.showSnackbar(it) }
                        reloads++
                    }
                }
            } else {
                null
            },
        )
    }

    actionsFor?.let { item ->
        ItemActionsSheet(
            item = item,
            shopping = shopping,
            onStatus = { status -> actionsFor = null; mutate { container.api.setStatus(item.id, status) } },
            onQuantity = { quantity ->
                actionsFor = null
                mutate { container.api.updateItem(item.id, kotlinx.serialization.json.buildJsonObject { put("quantity", kotlinx.serialization.json.JsonPrimitive(quantity)) }) }
            },
            onOpen = { actionsFor = null; openItem(item.id) },
            onDismiss = { actionsFor = null },
            onDelete = { actionsFor = null; deleting = item },
            onAiSort = if (aiSort) {
                { actionsFor = null; mutate { container.api.sortItem(item.id) } }
            } else {
                null
            },
        )
    }

    deleting?.let { item ->
        AlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text("Delete \"${item.title}\"?") },
            text = { Text("It and its history are removed for everyone who can see the list.") },
            confirmButton = {
                TextButton(onClick = {
                    deleting = null
                    mutate { container.api.deleteItem(item.id) }
                }) { Text("Delete") }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("Cancel") } },
        )
    }

    deletingSection?.let { section ->
        AlertDialog(
            onDismissRequest = { deletingSection = null },
            title = { Text("Delete section \"${section.name}\"?") },
            text = { Text("Its items stay in the list, with no section.") },
            confirmButton = {
                TextButton(onClick = {
                    deletingSection = null
                    mutate { container.api.deleteSection(section.id) }
                }) { Text("Delete") }
            },
            dismissButton = { TextButton(onClick = { deletingSection = null }) { Text("Cancel") } },
        )
    }

    if (addingSection) {
        NewSectionDialog(
            onDismiss = { addingSection = false },
            onCreate = { name ->
                addingSection = false
                mutate { container.api.createSection(listId, name) }
            },
        )
    }

    pastQuantityFor?.let { item ->
        AlertDialog(
            onDismissRequest = { pastQuantityFor = null },
            title = { Text("Add ${item.title}") },
            text = {
                QuantityStepper(1) { quantity ->
                    pastQuantityFor = null
                    mutate { container.api.addBack(item.id, quantity) }
                }
            },
            confirmButton = {},
            dismissButton = { TextButton(onClick = { pastQuantityFor = null }) { Text("Cancel") } },
        )
    }
}

/** A bought item: tap adds it back (×1), long press asks how many. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PastItemRow(item: Item, enabled: Boolean, onAdd: () -> Unit, onLongPress: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .combinedClickable(enabled = enabled, onClick = onAdd, onLongClick = onLongPress)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Filled.AddCircleOutline, "Add back", tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(22.dp))
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(item.title, style = MaterialTheme.typography.bodyLarge)
        }
        Text(
            if (item.timesAdded == 1) "once" else "${item.timesAdded}×",
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}

/** A section's heading with its open count; editors get a menu to delete it. */
@Composable
private fun SectionHeading(row: ListRow.Heading, canEdit: Boolean, onDelete: () -> Unit, modifier: Modifier = Modifier) {
    var menu by remember { mutableStateOf(false) }
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
        GroupHeading(
            row.section.name,
            trailing = row.count.takeIf { it > 0 }?.toString(),
            modifier = Modifier.weight(1f),
        )
        if (canEdit) {
            Box {
                IconButton(onClick = { menu = true }, modifier = Modifier.size(40.dp)) {
                    Icon(
                        Icons.Filled.MoreVert,
                        "Section options",
                        tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.size(18.dp),
                    )
                }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(
                        text = { Text("Delete section") },
                        onClick = { menu = false; onDelete() },
                    )
                }
            }
        }
    }
}

@Composable
private fun NewSectionDialog(onDismiss: () -> Unit, onCreate: (String) -> Unit) {
    var name by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("New section") },
        text = {
            OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
        },
        confirmButton = {
            TextButton(onClick = { onCreate(name.trim()) }, enabled = name.isNotBlank()) { Text("Create") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** A row of the list screen in order: section headings and the items under them. */
sealed interface ListRow {
    val key: String

    data class Entry(val item: Item) : ListRow {
        override val key get() = item.id
    }

    data class Heading(val section: Section, val count: Int) : ListRow {
        override val key get() = "section-" + section.id
    }
}

/** Unsectioned items first, then each section's heading and items. */
private fun buildRows(detail: ListDetail, visible: List<Item>): List<ListRow> {
    val bySection = visible.groupBy { it.sectionId }
    return buildList {
        bySection[null].orEmpty().forEach { add(ListRow.Entry(it)) }
        detail.sections.forEach { section ->
            val items = bySection[section.id].orEmpty()
            add(ListRow.Heading(section, items.size))
            items.forEach { add(ListRow.Entry(it)) }
        }
    }
}
