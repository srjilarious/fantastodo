package com.fantastodo.app.ui

import android.net.Uri
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Assignment
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.automirrored.filled.Notes
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Checklist
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.ShoppingCart
import androidx.compose.material.icons.filled.Today
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DrawerState
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.NavigationDrawerItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import com.fantastodo.app.AppContainer
import com.fantastodo.app.FantastodoApplication
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.ListTree
import com.fantastodo.app.data.TodoList
import com.fantastodo.app.push.DeepLink
import com.fantastodo.app.ui.agenda.AgendaScreen
import com.fantastodo.app.ui.agenda.AgendaView
import com.fantastodo.app.ui.agenda.SearchScreen
import com.fantastodo.app.ui.item.ItemScreen
import com.fantastodo.app.ui.list.ListScreen
import com.fantastodo.app.ui.login.LoginScreen
import com.fantastodo.app.ui.settings.SettingsScreen
import kotlinx.coroutines.launch

@Composable
fun rememberContainer(): AppContainer {
    val context = LocalContext.current
    return remember { (context.applicationContext as FantastodoApplication).container }
}

/** Sign-in, or the app with its drawer of lists. */
@Composable
fun FantastodoRoot(
    pendingSso: Uri?,
    onSsoHandled: () -> Unit,
    pendingLink: DeepLink?,
    onLinkHandled: () -> Unit,
    onSignedIn: () -> Unit,
) {
    val container = rememberContainer()
    val session by container.store.session.collectAsState()

    if (session == null) {
        LoginScreen(pendingSso = pendingSso, onSsoHandled = onSsoHandled, onSignedIn = onSignedIn)
    } else {
        MainScreen(pendingLink, onLinkHandled)
    }
}

@Composable
private fun MainScreen(pendingLink: DeepLink?, onLinkHandled: () -> Unit) {
    val container = rememberContainer()
    val nav = rememberNavController()
    val drawer = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    var tree by remember { mutableStateOf<ListTree?>(null) }
    var reloads by remember { mutableIntStateOf(0) }
    var creatingList by remember { mutableStateOf(false) }

    LaunchedEffect(reloads) {
        runCatching { container.api.lists() }.onSuccess { tree = it }
    }
    LaunchedEffect(Unit) { container.listsChanged.collect { reloads++ } }

    LaunchedEffect(pendingLink) {
        val link = pendingLink ?: return@LaunchedEffect
        link.listId?.let { nav.navigate("list/$it") }
        link.itemId?.let { nav.navigate("item/$it") }
        onLinkHandled()
    }

    val openDrawer: () -> Unit = { scope.launch { drawer.open() } }
    val backEntry by nav.currentBackStackEntryAsState()
    val route = backEntry?.destination?.route
    val currentListId = backEntry?.arguments?.getString("id")

    ModalNavigationDrawer(
        drawerState = drawer,
        drawerContent = {
            Drawer(
                tree = tree,
                route = route,
                currentListId = currentListId,
                onNavigate = { destination ->
                    scope.launch { drawer.close() }
                    nav.navigate(destination) {
                        popUpTo("today") { inclusive = destination == "today" }
                        launchSingleTop = true
                    }
                },
                onNewList = {
                    scope.launch { drawer.close() }
                    creatingList = true
                },
            )
        },
    ) {
        NavHost(nav, startDestination = "today") {
            composable("today") { AgendaScreen(AgendaView.Today, openDrawer, nav::openItem, nav::navigate) }
            composable("upcoming") { AgendaScreen(AgendaView.Upcoming, openDrawer, nav::openItem, nav::navigate) }
            composable("assigned") { AgendaScreen(AgendaView.Assigned, openDrawer, nav::openItem, nav::navigate) }
            composable("search") { SearchScreen(openDrawer, nav::openItem) }
            composable("list/{id}") { entry ->
                ListScreen(entry.arguments?.getString("id")!!, openDrawer, nav::openItem)
            }
            composable("item/{id}") { entry ->
                ItemScreen(entry.arguments?.getString("id")!!, onBack = { nav.popBackStack() })
            }
            composable("settings") { SettingsScreen(openDrawer) }
        }
    }

    if (creatingList) {
        NewListDialog(
            parents = tree?.lists.orEmpty(),
            onDismiss = { creatingList = false },
            onCreate = { name, kind, parentId ->
                scope.launch {
                    try {
                        val list = container.api.createList(name, kind, parentId)
                        creatingList = false
                        container.changed()
                        nav.navigate("list/${list.id}")
                    } catch (_: ApiException) {
                    }
                }
            },
        )
    }
}

private fun NavHostController.openItem(id: String) = navigate("item/$id")

@Composable
private fun Drawer(
    tree: ListTree?,
    route: String?,
    currentListId: String?,
    onNavigate: (String) -> Unit,
    onNewList: () -> Unit,
) {
    ModalDrawerSheet(modifier = Modifier.width(300.dp)) {
        LazyColumn(contentPadding = PaddingValues(vertical = 12.dp)) {
            item {
                Text(
                    "Fantastodo",
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.padding(horizontal = 28.dp, vertical = 12.dp),
                )
            }
            item { DrawerLink("Today", Icons.Filled.Today, route == "today") { onNavigate("today") } }
            item { DrawerLink("Upcoming", Icons.Filled.CalendarMonth, route == "upcoming") { onNavigate("upcoming") } }
            item { DrawerLink("Assigned to me", Icons.AutoMirrored.Filled.Assignment, route == "assigned") { onNavigate("assigned") } }
            item { DrawerLink("Search", Icons.Filled.Search, route == "search") { onNavigate("search") } }
            item { HorizontalDivider(Modifier.padding(horizontal = 28.dp, vertical = 8.dp)) }

            val lists = flatten(tree?.lists.orEmpty(), 0)
            items(lists, key = { it.first.id }) { (list, depth) ->
                ListLink(list, depth, list.id == currentListId) { onNavigate("list/${list.id}") }
            }
            item {
                Row(
                    Modifier.fillMaxWidth().clickable(onClick = onNewList).padding(horizontal = 28.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.Add, null, modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.width(12.dp))
                    Text("New list", color = MaterialTheme.colorScheme.primary)
                }
            }

            val shared = flatten(tree?.shared.orEmpty(), 0)
            if (shared.isNotEmpty()) {
                item {
                    Text(
                        "Shared with me",
                        style = MaterialTheme.typography.labelLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(horizontal = 28.dp, vertical = 8.dp),
                    )
                }
                items(shared, key = { "shared-" + it.first.id }) { (list, depth) ->
                    ListLink(list, depth, list.id == currentListId) { onNavigate("list/${list.id}") }
                }
            }

            item { HorizontalDivider(Modifier.padding(horizontal = 28.dp, vertical = 8.dp)) }
            item { DrawerLink("Settings", Icons.Filled.Settings, route == "settings") { onNavigate("settings") } }
        }
    }
}

private fun flatten(lists: List<TodoList>, depth: Int): List<Pair<TodoList, Int>> =
    lists.flatMap { listOf(it to depth) + flatten(it.children, depth + 1) }

fun listIcon(list: TodoList): ImageVector = when {
    list.inbox -> Icons.Filled.Inbox
    list.kind == "shopping" -> Icons.Filled.ShoppingCart
    list.kind == "checklist" -> Icons.Filled.Checklist
    list.kind == "notes" -> Icons.AutoMirrored.Filled.Notes
    else -> Icons.AutoMirrored.Filled.List
}

@Composable
private fun DrawerLink(label: String, icon: ImageVector, selected: Boolean, onClick: () -> Unit) {
    NavigationDrawerItem(
        label = { Text(label) },
        icon = { Icon(icon, null) },
        selected = selected,
        onClick = onClick,
        modifier = Modifier.padding(horizontal = 12.dp),
    )
}

@Composable
private fun ListLink(list: TodoList, depth: Int, selected: Boolean, onClick: () -> Unit) {
    NavigationDrawerItem(
        label = { Text(list.name, maxLines = 1) },
        icon = { Icon(listIcon(list), null) },
        badge = { if (list.openCount > 0) Text("${list.openCount}") },
        selected = selected,
        onClick = onClick,
        modifier = Modifier.padding(start = 12.dp + (depth * 16).dp, end = 12.dp),
    )
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun NewListDialog(parents: List<TodoList>, onDismiss: () -> Unit, onCreate: (String, String, String?) -> Unit) {
    var name by remember { mutableStateOf("") }
    var kind by remember { mutableStateOf("tasks") }
    var parentId by remember { mutableStateOf<String?>(null) }
    val choices = flatten(parents, 0).filterNot { it.first.inbox }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("New list") },
        text = {
            Column {
                OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                Spacer(Modifier.height(12.dp))
                androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                    listOf("tasks" to "Tasks", "shopping" to "Shopping", "checklist" to "Checklist", "notes" to "Notes").forEach { (value, label) ->
                        FilterChip(selected = kind == value, onClick = { kind = value }, label = { Text(label) })
                    }
                }
                if (choices.isNotEmpty()) {
                    Spacer(Modifier.height(8.dp))
                    Text("Inside", style = MaterialTheme.typography.labelLarge)
                    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                        FilterChip(selected = parentId == null, onClick = { parentId = null }, label = { Text("Top level") })
                        choices.forEach { (list, _) ->
                            FilterChip(selected = parentId == list.id, onClick = { parentId = list.id }, label = { Text(list.name) })
                        }
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = { onCreate(name.trim(), kind, parentId) }, enabled = name.isNotBlank()) { Text("Create") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

/** The drawer button for top bars. */
@Composable
fun MenuButton(onClick: () -> Unit) {
    IconButton(onClick = onClick) { Icon(androidx.compose.material.icons.Icons.Filled.Menu, "Lists") }
}
