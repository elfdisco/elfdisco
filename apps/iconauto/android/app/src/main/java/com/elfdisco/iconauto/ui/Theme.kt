package com.elfdisco.iconauto.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.elfdisco.iconauto.R

// The website's palette: rose smoke (light) and ash (dark), claret and gold.
private val Light = lightColorScheme(
    primary = Color(0xFF8D3350), onPrimary = Color.White,
    primaryContainer = Color(0xFFF2DCE3), onPrimaryContainer = Color(0xFF6F2640),
    secondary = Color(0xFF2F6F63), onSecondary = Color.White,
    tertiary = Color(0xFFC89A4E), onTertiary = Color(0xFF3A2A0E),
    background = Color(0xFFECE7E8), onBackground = Color(0xFF2B2420),
    surface = Color(0xFFFFFDFB), onSurface = Color(0xFF2B2420),
    surfaceVariant = Color(0xFFF3EDEA), onSurfaceVariant = Color(0xFF796F66),
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFFFFDFB),
    surfaceContainer = Color(0xFFF8F3F1), surfaceContainerHigh = Color(0xFFFFFDFB), surfaceContainerHighest = Color(0xFFF1EAE7),
    outline = Color(0xFFD9CDC2), outlineVariant = Color(0xFFE7DDD3),
    error = Color(0xFFB04A3E), onError = Color.White,
)

private val Dark = darkColorScheme(
    primary = Color(0xFFD06580), onPrimary = Color(0xFFFFF4F6),
    primaryContainer = Color(0xFF4A2433), onPrimaryContainer = Color(0xFFF6D4DE),
    secondary = Color(0xFF59A99A), onSecondary = Color(0xFF06231D),
    tertiary = Color(0xFFE3BD74), onTertiary = Color(0xFF2E2208),
    background = Color(0xFF23242A), onBackground = Color(0xFFF0EEF0),
    surface = Color(0xFF2D2E36), onSurface = Color(0xFFF0EEF0),
    surfaceVariant = Color(0xFF24252C), onSurfaceVariant = Color(0xFF9B9AA3),
    surfaceContainerLowest = Color(0xFF1E1F25), surfaceContainerLow = Color(0xFF2A2B32),
    surfaceContainer = Color(0xFF2D2E36), surfaceContainerHigh = Color(0xFF2F3038), surfaceContainerHighest = Color(0xFF383943),
    outline = Color(0xFF44454F), outlineVariant = Color(0xFF3C3D47),
    error = Color(0xFFE08A7E), onError = Color(0xFF2A0A06),
)

val Fraunces = FontFamily(Font(R.font.fraunces_semibold, FontWeight.SemiBold))

private val Type = Typography().let { t ->
    fun TextStyle.serif() = copy(fontFamily = Fraunces, fontWeight = FontWeight.SemiBold)
    t.copy(
        headlineLarge = t.headlineLarge.serif().copy(fontSize = 34.sp, lineHeight = 38.sp),
        headlineMedium = t.headlineMedium.serif(),
        headlineSmall = t.headlineSmall.serif().copy(fontSize = 24.sp, lineHeight = 30.sp),
        titleLarge = t.titleLarge.serif(),
    )
}

@Composable
fun IconAutoTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = if (isSystemInDarkTheme()) Dark else Light, typography = Type, content = content)
}

/** Headings: deep claret on light backgrounds, brighter claret on dark (as on the website). */
@Composable
fun headColor(): Color = if (isSystemInDarkTheme()) Color(0xFFD06580) else Color(0xFF6F2640)
