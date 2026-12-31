package com.fantastodo.app.data

import com.fantastodo.app.AppContainer

/** What happened to a quick add, for a snackbar. */
sealed interface QuickAddResult {
    data class Added(val item: Item, val otherList: Boolean, val sorting: Boolean = false) : QuickAddResult
    data object Queued : QuickAddResult
    data class Failed(val error: String) : QuickAddResult

    val message: String?
        get() = when (this) {
            is Added -> when {
                sorting -> "Sorting with AI…"
                otherList -> "Added to ${item.listName}"
                else -> null
            }
            Queued -> "Offline: saved, and it'll be added when you're back online"
            is Failed -> error
        }
}

/**
 * Adds an item from a quick-add line; with `sort`, it's queued for AI
 * sorting instead of parsed. Offline, the line is queued instead
 * (QuickAddQueue), so capture never fails.
 */
suspend fun AppContainer.quickAdd(
    text: String,
    listId: String?,
    defaultDueDate: String? = null,
    sort: Boolean = false,
): QuickAddResult =
    try {
        val item = api.quickAdd(text, listId, defaultDueDate = defaultDueDate, sort = sort)
        changed()
        QuickAddResult.Added(item, otherList = listId != null && item.listId != listId, sorting = item.aiSort == "pending")
    } catch (e: ApiException) {
        if (e.isNetwork) {
            quickAddQueue.add(PendingAdd(text = text, listId = listId, defaultDueDate = defaultDueDate, sort = sort))
            QuickAddResult.Queued
        } else {
            QuickAddResult.Failed(e.displayMessage())
        }
    }
