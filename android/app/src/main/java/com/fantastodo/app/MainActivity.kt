package com.fantastodo.app

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.fantastodo.app.push.DeepLink
import com.fantastodo.app.ui.FantastodoRoot
import com.fantastodo.app.ui.theme.FantastodoTheme

class MainActivity : ComponentActivity() {
    /** An SSO redirect (fantastodo://auth/callback?...) waiting for the sign-in screen. */
    private var pendingSso by mutableStateOf<Uri?>(null)

    /** A notification or widget tap waiting for navigation. */
    private var pendingLink by mutableStateOf<DeepLink?>(null)

    private val notificationPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleIntent(intent)

        setContent {
            FantastodoTheme {
                FantastodoRoot(
                    pendingSso = pendingSso,
                    onSsoHandled = { pendingSso = null },
                    pendingLink = pendingLink,
                    onLinkHandled = { pendingLink = null },
                    onSignedIn = { notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS) },
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent) {
        val data = intent.data
        if (data != null && data.scheme == "fantastodo" && data.host == "auth") {
            pendingSso = data
            return
        }
        DeepLink.fromIntent(intent)?.let { pendingLink = it }
    }
}
