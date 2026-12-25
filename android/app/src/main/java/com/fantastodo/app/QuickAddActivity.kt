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
 * is queued.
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

        setContent {
            FantastodoTheme {
                val scope = rememberCoroutineScope()
                Surface(shape = RoundedCornerShape(24.dp), tonalElevation = 6.dp, modifier = Modifier.fillMaxWidth()) {
                    Column(Modifier.padding(20.dp)) {
                        Text("Add to $listName", style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 12.dp))
                        QuickAddField(
                            placeholder = "What should you remember?",
                            startWithVoice = voice,
                            onAdd = { text ->
                                scope.launch {
                                    val result = container.quickAdd(text, listId)
                                    Toast.makeText(this@QuickAddActivity, result.message ?: "Added", Toast.LENGTH_SHORT).show()
                                    finish()
                                }
                            },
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

        fun intent(context: Context, listId: String?, listName: String?, voice: Boolean): Intent =
            Intent(context, QuickAddActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
                listId?.let { putExtra(EXTRA_LIST_ID, it) }
                listName?.let { putExtra(EXTRA_LIST_NAME, it) }
                putExtra(EXTRA_VOICE, voice)
            }
    }
}
