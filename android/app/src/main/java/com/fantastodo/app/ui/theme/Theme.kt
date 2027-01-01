package com.fantastodo.app.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import android.app.Activity
import com.fantastodo.app.FantastodoApplication

/** Priority colors, the same as the website's. */
object PriorityColors {
    val p1 = Color(0xFFE5484D)
    val p2 = Color(0xFFF76B15)
    val p3 = Color(0xFF3E83F8)
    val none = Color(0xFF8B8D98)

    fun of(priority: Int) = when (priority) {
        1 -> p1
        2 -> p2
        3 -> p3
        else -> none
    }
}

/**
 * The account's light or dark theme (the website's, from [Palettes]),
 * chosen by this phone's System/Light/Dark setting. With "Match wallpaper"
 * on (Android 12+), Material You colors instead.
 */
@Composable
fun FantastodoTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val store = (context.applicationContext as FantastodoApplication).container.store
    val appearance by store.appearance.collectAsState()
    val dark = when (appearance.mode) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    val wallpaper = appearance.wallpaper && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    val colors = remember(dark, wallpaper, appearance.light, appearance.dark) {
        when {
            wallpaper && dark -> dynamicDarkColorScheme(context)
            wallpaper -> dynamicLightColorScheme(context)
            dark -> Palettes.dark(appearance.dark).colorScheme()
            else -> Palettes.light(appearance.light).colorScheme()
        }
    }
    // enableEdgeToEdge picks status bar icon colors from the system's mode,
    // which is wrong when this phone's setting forces the other one.
    val view = LocalView.current
    if (!view.isInEditMode) {
        SideEffect {
            val window = (view.context as? Activity)?.window ?: return@SideEffect
            WindowCompat.getInsetsController(window, view).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = !dark
            }
        }
    }
    MaterialTheme(colorScheme = colors, content = content)
}
