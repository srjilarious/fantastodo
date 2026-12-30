package com.fantastodo.app.ui.list

import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.LazyListItemInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Drag to reorder rows of a LazyColumn by their keys. The caller keeps the
 * order: [onMove] says "put the row `from` where `to` is" as the dragged row
 * passes over another, and [onDrop] fires once at the end with the dragged
 * key. Rows that aren't reorderable (anything whose key [canTarget] refuses)
 * are never swapped with.
 */
class ReorderState(
    val listState: LazyListState,
    private val scope: CoroutineScope,
    private val haptics: HapticFeedback,
    private val canTarget: (Any) -> Boolean,
    private val onMove: (from: Any, to: Any) -> Unit,
    private val onDrop: (key: Any) -> Unit,
) {
    /** The key of the row being dragged, or null. */
    var draggingKey by mutableStateOf<Any?>(null)
        private set

    private var dragged by mutableFloatStateOf(0f)
    private var initialOffset by mutableFloatStateOf(0f)

    private val draggingInfo: LazyListItemInfo?
        get() = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == draggingKey }

    /** How far the dragged row is drawn from where the list lays it out. */
    val draggingOffset: Float
        get() = draggingInfo?.let { initialOffset + dragged - it.offset } ?: 0f

    fun start(key: Any) {
        val info = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == key } ?: return
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        draggingKey = key
        initialOffset = info.offset.toFloat()
        dragged = 0f
    }

    fun drag(delta: Float) {
        dragged += delta
        swapIfOver()
    }

    fun end() {
        val key = draggingKey ?: return
        draggingKey = null
        dragged = 0f
        onDrop(key)
    }

    /** Swaps with the row under the dragged row's middle, if there is one. */
    internal fun swapIfOver() {
        val info = draggingInfo ?: return
        val middle = (initialOffset + dragged + info.size / 2f).toInt()
        val target = listState.layoutInfo.visibleItemsInfo.firstOrNull {
            it.key != info.key && canTarget(it.key) && middle in it.offset until it.offset + it.size
        } ?: return

        // The list keeps its scroll anchored to the first visible row; moving
        // that row would scroll along with it, so pin the position first.
        val first = listState.firstVisibleItemIndex
        val firstOffset = listState.firstVisibleItemScrollOffset
        onMove(info.key, target.key)
        if (info.index == first || target.index == first) {
            scope.launch { listState.scrollToItem(first, firstOffset) }
        }
        haptics.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
    }

    /** Scroll speed (px per frame) when the dragged row nears an edge. */
    internal fun edgeScroll(): Float {
        val info = draggingInfo ?: return 0f
        val layout = listState.layoutInfo
        val top = initialOffset + dragged
        val bottom = top + info.size
        val zone = info.size.toFloat()
        return when {
            top < layout.viewportStartOffset + zone -> -(layout.viewportStartOffset + zone - top).coerceAtMost(zone) / 4f
            bottom > layout.viewportEndOffset - zone -> (bottom - (layout.viewportEndOffset - zone)).coerceAtMost(zone) / 4f
            else -> 0f
        }
    }
}

@Composable
fun rememberReorderState(
    listState: LazyListState,
    canTarget: (Any) -> Boolean,
    onMove: (from: Any, to: Any) -> Unit,
    onDrop: (key: Any) -> Unit,
): ReorderState {
    val scope = rememberCoroutineScope()
    val haptics = LocalHapticFeedback.current
    val currentCanTarget by rememberUpdatedState(canTarget)
    val currentOnMove by rememberUpdatedState(onMove)
    val currentOnDrop by rememberUpdatedState(onDrop)
    val state = remember(listState) {
        ReorderState(
            listState, scope, haptics,
            canTarget = { currentCanTarget(it) },
            onMove = { from, to -> currentOnMove(from, to) },
            onDrop = { currentOnDrop(it) },
        )
    }

    // Scroll while a row is held near the top or bottom edge.
    LaunchedEffect(state.draggingKey) {
        if (state.draggingKey == null) return@LaunchedEffect
        while (true) {
            val speed = state.edgeScroll()
            if (speed != 0f) {
                // The row stays under the finger while the list scrolls under it.
                if (listState.scrollBy(speed) != 0f) state.swapIfOver()
            }
            delay(16)
        }
    }
    return state
}

/** Makes this element (a drag handle) drag the row with [key]. */
fun Modifier.reorderHandle(state: ReorderState, key: Any): Modifier =
    pointerInput(state, key) {
        detectVerticalDragGestures(
            onDragStart = { state.start(key) },
            onVerticalDrag = { change, amount ->
                change.consume()
                state.drag(amount)
            },
            onDragEnd = { state.end() },
            onDragCancel = { state.end() },
        )
    }
