package com.fantastodo.app.ui.theme

import androidx.compose.material3.ColorScheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp

/**
 * One of the website's themes (Fantastodo.Themes, assets/css/app.css), as
 * daisyUI defines it: three background levels, the text color, and the
 * accent colors with the text that goes on them. Keep these in step with
 * app.css; the ids are what the server stores as light_theme / dark_theme.
 */
class Palette(
    val id: String,
    val name: String,
    val dark: Boolean,
    base100: Long,
    base200: Long,
    base300: Long,
    content: Long,
    primary: Long,
    onPrimary: Long,
    secondary: Long,
    onSecondary: Long,
    accent: Long,
    onAccent: Long,
    error: Long,
    onError: Long,
) {
    val background = Color(base100)
    val base200 = Color(base200)
    val base300 = Color(base300)
    val content = Color(content)
    val primary = Color(primary)
    val onPrimary = Color(onPrimary)
    val secondary = Color(secondary)
    val onSecondary = Color(onSecondary)
    val accent = Color(accent)
    val onAccent = Color(onAccent)
    val error = Color(error)
    val onError = Color(onError)

    /**
     * A Material color scheme from the palette. Surfaces step from the
     * background toward the text color (raised surfaces are lighter in dark
     * themes, darker in light ones); dimmed text and outlines are the text
     * color faded into the background.
     */
    fun colorScheme(): ColorScheme {
        fun raised(fraction: Float) = lerp(background, content, fraction)
        fun faded(fraction: Float) = lerp(content, background, fraction)
        val base = if (dark) darkColorScheme() else lightColorScheme()
        return base.copy(
            primary = primary,
            onPrimary = onPrimary,
            primaryContainer = lerp(primary, background, 0.7f),
            onPrimaryContainer = content,
            inversePrimary = primary,
            secondary = secondary,
            onSecondary = onSecondary,
            secondaryContainer = lerp(secondary, background, 0.7f),
            onSecondaryContainer = content,
            tertiary = accent,
            onTertiary = onAccent,
            tertiaryContainer = lerp(accent, background, 0.7f),
            onTertiaryContainer = content,
            background = background,
            onBackground = content,
            surface = background,
            onSurface = content,
            surfaceVariant = raised(0.10f),
            onSurfaceVariant = faded(0.30f),
            surfaceTint = primary,
            inverseSurface = content,
            inverseOnSurface = background,
            error = error,
            onError = onError,
            errorContainer = lerp(error, background, 0.7f),
            onErrorContainer = content,
            outline = faded(0.55f),
            outlineVariant = faded(0.82f),
            surfaceBright = raised(0.12f),
            surfaceDim = if (dark) base200 else raised(0.08f),
            surfaceContainerLowest = if (dark) base200 else background,
            surfaceContainerLow = raised(0.03f),
            surfaceContainer = raised(0.06f),
            surfaceContainerHigh = raised(0.09f),
            surfaceContainerHighest = raised(0.12f),
        )
    }
}

object Palettes {
    /** In the website's order: light themes, then dark. */
    val all = listOf(
        Palette("light", "Fantastodo Light", dark = false, 0xFFF8F8F8, 0xFFF2F2F2, 0xFFE4E4E7, 0xFF18181B, 0xFFFF6700, 0xFFFFF7ED, 0xFF6A7282, 0xFFF7F8FA, 0xFF000000, 0xFFFFFFFF, 0xFFEA003E, 0xFFFCEEEF),
        Palette("solarized-light", "Solarized Light", dark = false, 0xFFFDF6E3, 0xFFEEE8D5, 0xFFE2DBC5, 0xFF586E75, 0xFF268BD2, 0xFFFDF6E3, 0xFF6C71C4, 0xFFFDF6E3, 0xFF2AA198, 0xFFFDF6E3, 0xFFDC322F, 0xFFFDF6E3),
        Palette("catppuccin-latte", "Catppuccin Latte", dark = false, 0xFFEFF1F5, 0xFFE6E9EF, 0xFFDCE0E8, 0xFF4C4F69, 0xFF8839EF, 0xFFEFF1F5, 0xFF1E66F5, 0xFFEFF1F5, 0xFF179299, 0xFFEFF1F5, 0xFFD20F39, 0xFFEFF1F5),
        Palette("vscode-light", "VS Code Light", dark = false, 0xFFFFFFFF, 0xFFF3F3F3, 0xFFE5E5E5, 0xFF1F1F1F, 0xFF005FB8, 0xFFFFFFFF, 0xFF0078D4, 0xFFFFFFFF, 0xFFAF00DB, 0xFFFFFFFF, 0xFFE51400, 0xFFFFFFFF),
        Palette("dark", "Fantastodo Dark", dark = true, 0xFF191E23, 0xFF111519, 0xFF090C10, 0xFFECF9FF, 0xFF605DFF, 0xFFEDF1FE, 0xFF605DFF, 0xFFEDF1FE, 0xFF8C4FFF, 0xFFF2F0FC, 0xFFEA003E, 0xFFFCEEEF),
        Palette("solarized-dark", "Solarized Dark", dark = true, 0xFF00141B, 0xFF001015, 0xFF021B22, 0xFF93A1A1, 0xFF268BD2, 0xFFFDF6E3, 0xFF6C71C4, 0xFFFDF6E3, 0xFF2AA198, 0xFF002B36, 0xFFDC322F, 0xFF002B36),
        Palette("tokyo-night", "Tokyo Night", dark = true, 0xFF101119, 0xFF0D0D13, 0xFF1B1F2E, 0xFFCCD7FF, 0xFF7AA2F7, 0xFF1A1B26, 0xFFBB9AF7, 0xFF1A1B26, 0xFF7DCFFF, 0xFF1A1B26, 0xFFF7768E, 0xFF1A1B26),
        Palette("cobalt", "Cobalt", dark = true, 0xFF0F2433, 0xFF0C161E, 0xFF133045, 0xFFFFFFFF, 0xFFFFC600, 0xFF193549, 0xFF0088FF, 0xFFFFFFFF, 0xFFFF9D00, 0xFF193549, 0xFFFF628C, 0xFF193549),
        Palette("vscode-dark", "VS Code Dark", dark = true, 0xFF131313, 0xFF181819, 0xFF292929, 0xFFE0E0E0, 0xFF0078D4, 0xFFFFFFFF, 0xFF3794FF, 0xFFFFFFFF, 0xFFC586C0, 0xFF1E1E1E, 0xFFF14C4C, 0xFF1E1E1E),
        Palette("github-dark", "GitHub Dark", dark = true, 0xFF060606, 0xFF020305, 0xFF1A1F26, 0xFFE6EDF3, 0xFF58A6FF, 0xFF060606, 0xFFBC8CFF, 0xFF060606, 0xFF39C5CF, 0xFF060606, 0xFFF85149, 0xFF060606),
        Palette("gruvbox-dark", "Gruvbox Dark", dark = true, 0xFF121212, 0xFF0D0D0D, 0xFF262626, 0xFFEBDBB2, 0xFFFE8019, 0xFF121212, 0xFF83A598, 0xFF121212, 0xFF8EC07C, 0xFF121212, 0xFFFB4934, 0xFF121212),
    )

    val light = all.filterNot { it.dark }
    val dark = all.filter { it.dark }

    fun light(id: String?) = light.firstOrNull { it.id == id } ?: light.first()
    fun dark(id: String?) = dark.firstOrNull { it.id == id } ?: dark.first()
}
