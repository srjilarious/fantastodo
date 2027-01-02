package com.fantastodo.app.ui

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat

/**
 * Voice input for a text field. [listening] is true while the mic is open;
 * [toggle] starts or stops it; [cancel] stops it and drops any words still
 * in flight.
 */
class VoiceInput(
    val listening: Boolean,
    val toggle: () -> Unit,
    val cancel: () -> Unit,
)

/**
 * Speech to text that keeps going across pauses. The phone's recognizer ends
 * an utterance after about a second of silence, so each time it does we
 * start it again, until the user taps stop or says nothing for one whole
 * round (the recognizer's own no-speech timeout, about five seconds).
 *
 * `onPartial` gets the words of the current utterance as they are heard (to
 * show live); `onFinal` gets each finished utterance. Needs the microphone
 * permission, which it asks for on first use; when that is denied or the
 * in-app recognizer is missing, it falls back to the system's speech dialog,
 * which stops at the first pause.
 */
@Composable
fun rememberVoiceInput(onPartial: (String) -> Unit, onFinal: (String) -> Unit): VoiceInput {
    val context = LocalContext.current
    val currentOnPartial by rememberUpdatedState(onPartial)
    val currentOnFinal by rememberUpdatedState(onFinal)
    var listening by remember { mutableStateOf(false) }

    val dialogLauncher = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) {
            result.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()?.let { currentOnFinal(it) }
        }
    }
    fun openDialog() {
        val intent = recognizerIntent().putExtra(RecognizerIntent.EXTRA_PROMPT, "What should I remember?")
        runCatching { dialogLauncher.launch(intent) }
    }

    val available = remember { SpeechRecognizer.isRecognitionAvailable(context) }
    val recognizer = remember { if (available) SpeechRecognizer.createSpeechRecognizer(context) else null }

    fun start() {
        val r = recognizer ?: return openDialog()
        listening = true
        r.startListening(recognizerIntent().putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true))
    }
    fun stop() {
        listening = false
        recognizer?.stopListening()
    }
    fun cancel() {
        listening = false
        recognizer?.cancel()
    }

    DisposableEffect(recognizer) {
        recognizer?.setRecognitionListener(object : RecognitionListener {
            override fun onPartialResults(partialResults: Bundle?) {
                firstResult(partialResults)?.let { currentOnPartial(it) }
            }

            override fun onResults(results: Bundle?) {
                val heard = firstResult(results)
                if (heard != null) currentOnFinal(heard)
                // The utterance ended at a pause: listen again unless the user
                // stopped us. A round with nothing heard ends the session.
                if (listening && heard != null) {
                    recognizer?.startListening(recognizerIntent().putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true))
                } else {
                    listening = false
                }
            }

            override fun onError(error: Int) {
                // Speech timeout or no match: the user went quiet. Anything
                // else (no network, busy, permissions) also ends the session.
                listening = false
            }

            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        onDispose { recognizer?.destroy() }
    }

    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) start() else openDialog()
    }

    return VoiceInput(
        listening = listening,
        toggle = {
            when {
                listening -> stop()
                recognizer == null -> openDialog()
                hasMicPermission(context) -> start()
                else -> permissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
            }
        },
        cancel = { if (listening) cancel() },
    )
}

private fun recognizerIntent(): Intent =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        // Hints for a longer pause before an utterance ends; many recognizers
        // ignore them, which is why we also restart after each one.
        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2500L)
        putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 2500L)
    }

private fun firstResult(bundle: Bundle?): String? =
    bundle?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.takeIf { it.isNotBlank() }

private fun hasMicPermission(context: Context): Boolean =
    ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
