package com.fantastodo.app.ui.agenda

import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.Agenda
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.Item
import com.fantastodo.app.data.quickAdd
import com.fantastodo.app.ui.EmptyState
import com.fantastodo.app.ui.Format
import com.fantastodo.app.ui.GroupHeading
import com.fantastodo.app.ui.ItemActionsSheet
import com.fantastodo.app.ui.ItemRow
import com.fantastodo.app.ui.MenuButton
import com.fantastodo.app.ui.QuickAddSheet
import com.fantastodo.app.ui.rememberContainer
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

enum class AgendaView(val title: String, val empty: String) {
    Today("Today", "Nothing due today."),
    Upcoming("Upcoming", "Nothing due in the next two weeks."),
    Assigned("Assigned to me", "Nothing is assigned to you."),
}

/** Today, Upcoming or Assigned: items from every list, grouped by day. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgendaScreen(
    view: AgendaView,
    openDrawer: () -> Unit,
    openItem: (String) -> Unit,
    @Suppress("UNUSED_PARAMETER") navigate: (String) -> Unit,
) {
    val container = rememberContainer()
    val session by container.store.session.collectAsState()
    val aiSort = session?.me?.aiSort == true
    val scope = rememberCoroutineScope()
    val snackbar = remember { SnackbarHostState() }
    var agenda by remember { mutableStateOf<Agenda?>(null) }
    var reloads by remember { mutableIntStateOf(0) }
    var refreshing by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var actionsFor by remember { mutableStateOf<Item?>(null) }

    LaunchedEffect(view, reloads) {
        try {
            agenda = when (view) {
                AgendaView.Today -> container.api.today()
                AgendaView.Upcoming -> container.api.upcoming()
                AgendaView.Assigned -> container.api.assigned()
            }
        } catch (e: ApiException) {
            snackbar.showSnackbar(e.displayMessage())
        }
        refreshing = false
    }
    LaunchedEffect(Unit) { container.listsChanged.collect { reloads++ } }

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

    Scaffold(
        topBar = { TopAppBar(title = { Text(view.title) }, navigationIcon = { MenuButton(openDrawer) }) },
        floatingActionButton = { FloatingActionButton(onClick = { adding = true }) { Icon(Icons.Filled.Add, "Add") } },
        snackbarHost = { SnackbarHost(snackbar) },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = { refreshing = true; reloads++ },
            modifier = Modifier.padding(padding).fillMaxSize(),
        ) {
            val current = agenda ?: return@PullToRefreshBox
            val today = Format.parseDate(current.today) ?: Format.today()

            LazyColumn(contentPadding = PaddingValues(bottom = 96.dp), modifier = Modifier.fillMaxSize()) {
                if (current.items.isEmpty()) item { EmptyState(view.empty) }

                val groups = current.items.groupBy { item ->
                    val due = Format.parseDate(item.dueDate)
                    when {
                        due == null -> "No date"
                        due < today -> "Overdue"
                        else -> Format.day(due, today)
                    }
                }
                groups.forEach { (heading, items) ->
                    item(key = "heading-$heading") {
                        GroupHeading(
                            heading,
                            color = if (heading == "Overdue") MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                            trailing = "${items.size}",
                        )
                    }
                    items(items, key = { it.id }) { item ->
                        ItemRow(
                            item = item,
                            canEdit = true,
                            showList = true,
                            onBubble = { mutate { container.api.setStatus(item.id, "next") } },
                            onLongPress = { actionsFor = item },
                            onOpen = { openItem(item.id) },
                        )
                    }
                }
            }
        }
    }

    if (adding) {
        QuickAddSheet(
            placeholder = if (view == AgendaView.Today) "Add for today" else "Add to the Inbox",
            hint = "Use #list to file it, and a date like \"fri at 10am\".",
            onAdd = { text ->
                scope.launch {
                    val due = if (view == AgendaView.Today) Format.today().toString() else null
                    container.quickAdd(text, null, defaultDueDate = due).message?.let { snackbar.showSnackbar(it) }
                    reloads++
                }
            },
            onDismiss = { adding = false },
            onSort = if (aiSort) {
                { text ->
                    scope.launch {
                        container.quickAdd(text, null, sort = true).message?.let { snackbar.showSnackbar(it) }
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
            shopping = false,
            onStatus = { status -> actionsFor = null; mutate { container.api.setStatus(item.id, status) } },
            onQuantity = {},
            onOpen = { actionsFor = null; openItem(item.id) },
            onDismiss = { actionsFor = null },
            onAiSort = if (aiSort) {
                { actionsFor = null; mutate { container.api.sortItem(item.id) } }
            } else {
                null
            },
        )
    }
}

/** Titles and notes across all lists. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchScreen(openDrawer: () -> Unit, openItem: (String) -> Unit) {
    val container = rememberContainer()
    val scope = rememberCoroutineScope()
    var query by remember { mutableStateOf("") }
    var results by remember { mutableStateOf<List<Item>>(emptyList()) }
    var reloads by remember { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }

    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    LaunchedEffect(query, reloads) {
        if (query.isBlank()) {
            results = emptyList()
            return@LaunchedEffect
        }
        delay(250) // Wait for typing to pause.
        runCatching { container.api.search(query.trim()) }.onSuccess { results = it.items }
    }

    Scaffold(topBar = { TopAppBar(title = { Text("Search") }, navigationIcon = { MenuButton(openDrawer) }) }) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            item {
                OutlinedTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = { Text("Search items and notes") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(16.dp).focusRequester(focus),
                )
            }
            if (query.isNotBlank() && results.isEmpty()) item { EmptyState("No matches.") }
            items(results, key = { it.id }) { item ->
                ItemRow(
                    item = item,
                    canEdit = true,
                    showList = true,
                    onBubble = {
                        scope.launch {
                            runCatching { container.api.setStatus(item.id, "next") }
                            container.changed()
                            reloads++
                        }
                    },
                    onLongPress = { openItem(item.id) },
                    onOpen = { openItem(item.id) },
                )
            }
        }
    }
}
