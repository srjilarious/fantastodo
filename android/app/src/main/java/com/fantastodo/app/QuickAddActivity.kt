package com.fantastodo.app

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.fantastodo.app.data.quickAdd
import com.fantastodo.app.ui.QuickAddField
import com.fantastodo.app.ui.theme.FantastodoTheme
import kotlinx.coroutines.launch

/**
 * Quick add as a small dialog over the home screen, opened from the widget.
 * Typed or spoken text goes to the given list (default: Inbox); offline it
 * is queued. From the widget's wand, the text is queued for AI sorting
 * instead (plain Enter still adds it as usual).
 */
class QuickAddActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val container = (application as FantastodoApplication).container

        if (container.store.session.value == null) {
            startActivity(Intent(this, MainActivity::class.java))
            finish()
            return
        }

        val listId = intent.getStringExtra(EXTRA_LIST_ID)
        val listName = intent.getStringExtra(EXTRA_LIST_NAME) ?: "Inbox"
        val voice = intent.getBooleanExtra(EXTRA_VOICE, false)
        val sortFirst = intent.getBooleanExtra(EXTRA_SORT, false)
        val aiSort = container.store.session.value?.me?.aiSort == true

        setContent {
            FantastodoTheme {
                val scope = rememberCoroutineScope()
                Surface(shape = RoundedCornerShape(24.dp), tonalElevation = 6.dp, modifier = Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(20.dp)) {
                        Text(
                            if (sortFirst && aiSort) "Say it; AI sorts it" else "Add to $listName",
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.padding(bottom = 12.dp),
                        )
                        fun add(text: String, sort: Boolean) {
                            scope.launch {
                                val result = container.quickAdd(text, listId, sort = sort)
                                Toast.makeText(this@QuickAddActivity, result.message ?: "Added", Toast.LENGTH_SHORT).show()
                                finish()
                            }
                        }
                        QuickAddField(
                            placeholder = if (sortFirst && aiSort) "e.g. milk and eggs for Target" else "What should you remember?",
                            startWithVoice = voice,
                            // From the wand, the keyboard's send sorts too.
                            onAdd = { text -> add(text, sort = sortFirst && aiSort) },
                            onSort = if (aiSort) { text -> add(text, sort = true) } else null,
                        )
                    }
                }
            }
        }
    }

    companion object {
        const val EXTRA_LIST_ID = "fantastodo.quick_add.list_id"
        const val EXTRA_LIST_NAME = "fantastodo.quick_add.list_name"
        const val EXTRA_VOICE = "fantastodo.quick_add.voice"
        const val EXTRA_SORT = "fantastodo.quick_add.sort"

        fun intent(context: Context, listId: String?, listName: String?, voice: Boolean, sort: Boolean = false): Intent =
            Intent(context, QuickAddActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
                listId?.let { putExtra(EXTRA_LIST_ID, it) }
                listName?.let { putExtra(EXTRA_LIST_NAME, it) }
                putExtra(EXTRA_VOICE, voice)
                putExtra(EXTRA_SORT, sort)
            }
    }
}
