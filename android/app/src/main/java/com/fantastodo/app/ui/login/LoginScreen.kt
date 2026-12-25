package com.fantastodo.app.ui.login

import android.content.Context
import android.net.Uri
import android.os.Build
import android.util.Base64
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.fantastodo.app.AppContainer
import com.fantastodo.app.data.ApiException
import com.fantastodo.app.data.Providers
import com.fantastodo.app.data.SessionStore
import com.fantastodo.app.data.Tokens
import com.fantastodo.app.ui.rememberContainer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import java.security.MessageDigest
import java.security.SecureRandom

/**
 * Sign-in in two steps: the server address (anyone can host Fantastodo),
 * then whatever that server offers: password, Google, or its OIDC provider.
 */
@Composable
fun LoginScreen(pendingSso: Uri?, onSsoHandled: () -> Unit, onSignedIn: () -> Unit) {
    val container = rememberContainer()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var server by remember { mutableStateOf(container.store.serverUrl.value) }
    var providers by remember { mutableStateOf<Providers?>(null) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun act(block: suspend () -> Unit) {
        busy = true
        error = null
        scope.launch {
            try {
                block()
            } catch (e: ApiException) {
                error = e.displayMessage()
            } finally {
                busy = false
            }
        }
    }

    fun signIn(getTokens: suspend () -> Tokens) = act {
        val tokens = getTokens()
        container.store.signIn(tokens, container.api.me(tokens))
        onSignedIn()
    }

    // Back from the browser: fantastodo://auth/callback?code=... or ?error=...
    LaunchedEffect(pendingSso) {
        val uri = pendingSso ?: return@LaunchedEffect
        onSsoHandled()
        val code = uri.getQueryParameter("code")
        if (code == null) {
            error = uri.getQueryParameter("message") ?: "Sign-in was cancelled."
        } else {
            signIn {
                val verifier = container.store.takePkceVerifier()
                    ?: throw ApiException(0, "pkce", "Sign-in expired. Please try again.")
                container.api.exchangeSsoCode(code, verifier, deviceName())
            }
        }
    }

    Surface(Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .safeDrawingPadding()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Spacer(Modifier.height(48.dp))
            Text("Fantastodo", style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.SemiBold)
            Text(
                "Todos, reminders, shopping lists and notes",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(24.dp))

            val narrow = Modifier.fillMaxWidth().widthIn(max = 420.dp)
            val current = providers

            if (current == null) {
                OutlinedTextField(
                    value = server,
                    onValueChange = { server = it },
                    label = { Text("Server") },
                    placeholder = { Text("todo.example.com") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go),
                    keyboardActions = KeyboardActions(onGo = {
                        act { providers = connect(container, server).also { server = container.store.serverUrl.value } }
                    }),
                    modifier = narrow,
                )
                Button(
                    onClick = { act { providers = connect(container, server).also { server = container.store.serverUrl.value } } },
                    enabled = !busy && server.isNotBlank(),
                    modifier = narrow,
                ) { Text("Continue") }
            } else {
                Text(server, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                TextButton(onClick = { providers = null; error = null }) { Text("Change server") }

                current.oidc?.let { oidc ->
                    Button(onClick = { startSso(context, container, scope, "oidc") }, enabled = !busy, modifier = narrow) {
                        Text("Sign in with ${oidc.name}")
                    }
                }
                if (current.google) {
                    OutlinedButton(onClick = { startSso(context, container, scope, "google") }, enabled = !busy, modifier = narrow) {
                        Text("Sign in with Google")
                    }
                }
                if (current.password) {
                    if (current.oidc != null || current.google) HorizontalDivider(narrow.padding(vertical = 8.dp))
                    OutlinedTextField(
                        value = email,
                        onValueChange = { email = it },
                        label = { Text("Email") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
                        modifier = narrow,
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        label = { Text("Password") },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { signIn { container.api.login(email.trim(), password, deviceName()) } }),
                        modifier = narrow,
                    )
                    Button(
                        onClick = { signIn { container.api.login(email.trim(), password, deviceName()) } },
                        enabled = !busy && email.isNotBlank() && password.isNotEmpty(),
                        modifier = narrow,
                    ) { Text("Sign in") }
                    Text(
                        "No password? Sign in on the website with an email link, then set one in Settings.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = narrow,
                    )
                }
            }

            if (busy) CircularProgressIndicator()
            error?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = narrow) }
        }
    }
}

/** Checks the server answers like Fantastodo and saves its address. */
private suspend fun connect(container: AppContainer, server: String): Providers {
    val normalized = SessionStore.normalizeServer(server)
    val providers = container.api.providers(normalized)
    container.store.setServerUrl(normalized)
    return providers
}

/** Opens the SSO page in a Custom Tab; the server redirects back to MainActivity. */
private fun startSso(context: Context, container: AppContainer, scope: CoroutineScope, provider: String) {
    scope.launch {
        val verifier = base64Url(ByteArray(32).also { SecureRandom().nextBytes(it) })
        container.store.savePkceVerifier(verifier)
        val challenge = base64Url(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
        val url = "${container.store.serverUrl.value}/auth/$provider?client=mobile&code_challenge=$challenge"
        CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
    }
}

private fun base64Url(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

private fun deviceName(): String = listOfNotNull(Build.MANUFACTURER, Build.MODEL).joinToString(" ").ifBlank { "Android" }
