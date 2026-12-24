package com.elfdisco.iconauto.ui

import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.drawable.Drawable
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderState
import androidx.compose.material3.SliderDefaults
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.ui.unit.DpSize
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.drawable.toBitmap
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.elfdisco.iconauto.core.Mode
import com.elfdisco.iconauto.core.Recipe
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

enum class Backdrop(val title: String) { BOTH("Dark and light"), DARK("Dark"), LIGHT("Light"), WALLPAPER("Wallpaper"), CHECKER("Transparency"), HOME("Home screen") }

/**
 * The whole app on one screen: the preview stays put at the top while the settings scroll below
 * it. [primary] is what the bottom buttons do; picking for a launcher swaps in "Use this icon".
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditorScreen(model: EditorModel, primary: PrimaryActions, startWithChooser: Boolean = false, target: String? = null) {
    val st by model.state.collectAsStateWithLifecycle()
    val snack = remember { SnackbarHostState() }
    var choosing by rememberSaveable { mutableStateOf(startWithChooser) }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let { choosing = false; model.open(it) } }
    val photos = { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
    val choose = { choosing = true }
    var backdrop by rememberSaveable { mutableStateOf(Backdrop.BOTH) }

    if (choosing) {
        Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) {
            StartChooser(
                onPicked = { bmp, name, _ -> choosing = false; model.use(bmp, name) },
                onReopen = { e -> choosing = false; model.reopen(e) },
                target = target,
                onPhotos = photos,
                onClose = { choosing = false; if (st.source == null) primary.onCancel?.invoke() },
            )
        }
        return
    }

    LaunchedEffect(st.error) { st.error?.let { snack.showSnackbar(it); model.clearError() } }
    val note = primary.message.value
    LaunchedEffect(note) { note?.let { snack.showSnackbar(it); primary.message.value = null } }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text(primary.title, style = MaterialTheme.typography.headlineSmall, color = headColor()) },
                actions = { if (st.source != null) IconButton(onClick = choose) { Icon(Icons.Outlined.AddPhotoAlternate, "Start from another icon") } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
            )
        },
        snackbarHost = { SnackbarHost(snack) },
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = { if (st.source != null) BottomButtons(model, primary) },
    ) { pad ->
        Column(Modifier.padding(pad).fillMaxSize()) {
            if (st.source == null) {
                Empty(loading = st.loading, onApp = choose, onPhotos = photos)
                return@Column
            }
            PreviewCard(st.preview, backdrop, onBackdrop = { backdrop = it }, info = sourceInfo(st))
            ModeRow(st.mode, model::setMode)
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 16.dp)) {
                Settings(st.recipe, st.mode, st.isDefault, model::edit, model::reset)
            }
        }
    }
}

/** What the bottom buttons do on each screen. */
class PrimaryActions(
    val title: String,
    val onSave: (suspend () -> Unit)?,
    val onShare: (suspend () -> Unit)?,
    val onUse: (suspend () -> Unit)?,
    val onCancel: (() -> Unit)? = null,
) { val message = mutableStateOf<String?>(null) }

private fun sourceInfo(st: EditorModel.State): String {
    val b = st.source?.bitmap ?: return ""
    var t = "${b.width} × ${b.height}"
    if (st.source.isP3) t += " · Display P3"
    if (minOf(b.width, b.height) < 1024) t += " · small: saves will be soft"
    return t
}

@Composable
private fun Empty(loading: Boolean, onApp: () -> Unit, onPhotos: () -> Unit) {
    Column(Modifier.fillMaxSize().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        if (loading) { CircularProgressIndicator(); return@Column }
        Text("Make app icons read cleanly", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
        Spacer(Modifier.height(8.dp))
        Text("IconAuto fits an icon, adds a soft edge light and a grounding shadow, and can size it for the macOS Dock.",
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        Spacer(Modifier.height(24.dp))
        Button(onClick = onApp, modifier = Modifier.height(52.dp)) {
            Icon(Icons.Outlined.GridView, null); Spacer(Modifier.width(8.dp)); Text("Start from an app's icon", fontSize = 16.sp)
        }
        Spacer(Modifier.height(10.dp))
        OutlinedButton(onClick = onPhotos, modifier = Modifier.height(52.dp)) {
            Icon(Icons.Outlined.AddPhotoAlternate, null); Spacer(Modifier.width(8.dp)); Text("Choose a picture", fontSize = 16.sp)
        }
    }
}

@Composable
private fun PreviewCard(preview: Bitmap?, backdrop: Backdrop, onBackdrop: (Backdrop) -> Unit, info: String) {
    val img = remember(preview) { preview?.asImageBitmap() }
    Surface(shape = RoundedCornerShape(18.dp), color = MaterialTheme.colorScheme.surface, tonalElevation = 1.dp,
        modifier = Modifier.padding(horizontal = 16.dp).fillMaxWidth()) {
        Column {
            Box(Modifier.fillMaxWidth().height(250.dp).clip(RoundedCornerShape(topStart = 18.dp, topEnd = 18.dp)), contentAlignment = Alignment.Center) {
                BackdropView(if (backdrop == Backdrop.HOME) Backdrop.WALLPAPER else backdrop)
                when {
                    img == null -> CircularProgressIndicator(color = Color.White)
                    backdrop == Backdrop.HOME -> HomeScreen(img)
                    else -> Image(img, "Preview", filterQuality = FilterQuality.High, modifier = Modifier.size(200.dp))
                }
            }
            Row(Modifier.padding(horizontal = 12.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Backdrop.entries.forEach { b -> Swatch(b, b == backdrop) { onBackdrop(b) }; Spacer(Modifier.width(8.dp)) }
                Text(info, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(start = 4.dp))
            }
        }
    }
}

@Composable
private fun BackdropView(b: Backdrop) {
    val mod = Modifier.fillMaxSize()
    when (b) {
        Backdrop.BOTH -> Row(mod) { Box(Modifier.weight(1f).fillMaxHeight().background(Color(0xFF15151A))); Box(Modifier.weight(1f).fillMaxHeight().background(Color(0xFFECEAF0))) }
        Backdrop.DARK -> Box(mod.background(Color(0xFF15151A)))
        Backdrop.LIGHT -> Box(mod.background(Color(0xFFECEAF0)))
        Backdrop.WALLPAPER, Backdrop.HOME -> Box(mod.background(Brush.linearGradient(listOf(Color(0xFF4B6CB7), Color(0xFF182848)))))
        Backdrop.CHECKER -> Canvas(mod) {
            val s = 12.dp.toPx()
            drawRect(Color(0xFFCFCBD6))
            var y = 0f; var row = 0
            while (y < size.height) { var x = if (row % 2 == 0) 0f else s
                while (x < size.width) { drawRect(Color(0xFFA9A4B4), Offset(x, y), Size(s, s)); x += 2 * s }
                y += s; row++ }
        }
    }
}

@Composable
private fun Swatch(b: Backdrop, selected: Boolean, onClick: () -> Unit) {
    Box(Modifier.size(32.dp).clip(RoundedCornerShape(9.dp))
        .border(2.dp, if (selected) MaterialTheme.colorScheme.primary else Color.Transparent, RoundedCornerShape(9.dp))
        .clickable(onClickLabel = b.title, onClick = onClick).padding(3.dp)) {
        Box(Modifier.fillMaxSize().clip(RoundedCornerShape(6.dp)).border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(6.dp)),
            contentAlignment = Alignment.Center) {
            BackdropView(b)
            if (b == Backdrop.HOME) Icon(Icons.Outlined.GridView, b.title, tint = Color.White, modifier = Modifier.size(15.dp))
        }
    }
}

/**
 * The result at real home-screen size among your own apps, so you can see whether it holds its
 * shape and size next to them.
 */
@Composable
private fun HomeScreen(icon: ImageBitmap) {
    val context = LocalContext.current
    var others by remember { mutableStateOf<List<Pair<String, ImageBitmap>>>(emptyList()) }
    LaunchedEffect(Unit) {
        others = withContext(Dispatchers.IO) {
            val pm = context.packageManager
            val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
            pm.queryIntentActivities(launcher, PackageManager.MATCH_DEFAULT_ONLY)
                .filter { it.activityInfo.packageName != context.packageName }
                .sortedBy { it.loadLabel(pm).toString().lowercase() }
                .take(7)
                .map { ri -> ri.loadLabel(pm).toString() to iconBitmap(ri.loadIcon(pm)) }
        }
    }
    val tile = 56.dp
    val cells = others.take(3) + listOf("This icon" to icon) + others.drop(3).take(4)
    Column(verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        cells.chunked(4).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                row.forEach { (label, bmp) ->
                    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.width(tile + 12.dp)) {
                        Image(bmp, label, filterQuality = FilterQuality.High, modifier = Modifier.size(tile))
                        Spacer(Modifier.height(4.dp))
                        Text(label, color = Color.White, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            fontWeight = if (bmp === icon) FontWeight.SemiBold else FontWeight.Normal)
                    }
                }
            }
        }
    }
}

private fun iconBitmap(d: Drawable): ImageBitmap = d.toBitmap(192, 192).asImageBitmap()

@Composable
private fun ModeRow(mode: Mode, onMode: (Mode) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp)) {
        Mode.entries.forEachIndexed { i, m ->
            SegmentedButton(selected = m == mode, onClick = { onMode(m) }, shape = SegmentedButtonDefaults.itemShape(i, Mode.entries.size), colors = segColors()) {
                Text(m.title)
            }
        }
    }
}

@Composable
private fun Settings(r: Recipe, mode: Mode, isDefault: Boolean, edit: ((Recipe) -> Recipe) -> Unit, reset: () -> Unit) {
    Text(if (mode == Mode.MAC) "Fits the artwork to Apple's macOS grid (824 of 1024) with the standard shadow, so it matches the icons next to it in the Dock."
         else "As big as the apps around it, with an edge light so dark icons hold their shape.",
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Group("Layout")
    Text("Shape", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp))
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        listOf(true to "Apple icon", false to "As it comes").forEachIndexed { i, (a, label) ->
            SegmentedButton(selected = r.apple == a, onClick = { edit { it.copy(apple = a) } }, shape = SegmentedButtonDefaults.itemShape(i, 2), colors = segColors()) { Text(label) }
        }
    }
    SliderRow("Icon size", r.size, 0.6f..1f, "%.1f%%".format(r.size * 100)) { v -> edit { it.copy(size = v) } }
    SliderRow("Zoom artwork", r.zoom, 1f..1.6f, "${(r.zoom * 100).roundToInt()}%") { v -> edit { it.copy(zoom = v) } }
    Group("Edge light")
    SliderRow("Brightness", r.bright, 0f..0.7f, "${(r.bright * 100).toInt()}%") { v -> edit { it.copy(bright = v) } }
    SliderRow("Evenness", r.even, 0f..1f, "${(r.even * 100).toInt()}%") { v -> edit { it.copy(even = v) } }
    SliderRow("Light angle", r.angle, -180f..180f, angleLabel(r.angle)) { v -> edit { it.copy(angle = v) } }
    SliderRow("Focus", r.focus, 1f..4f, "%.1f×".format(r.focus)) { v -> edit { it.copy(focus = v) } }
    SliderRow("Opposite edge", r.far, 0f..1f, "${(r.far * 100).roundToInt()}%") { v -> edit { it.copy(far = v) } }
    SliderRow("Thickness", r.thick, 0.002f..0.03f, "%.1f".format(r.thick * 1000)) { v -> edit { it.copy(thick = v) } }
    SliderRow("Softness", r.soft, 0f..0.02f, "%.1f".format(r.soft * 1000)) { v -> edit { it.copy(soft = v) } }
    Group("Shadow")
    SliderRow("Strength", r.shop, 0f..0.6f, "${(r.shop * 100).toInt()}%") { v -> edit { it.copy(shop = v) } }
    SliderRow("Blur", r.shbl, 0f..0.08f, "%.0f".format(r.shbl * 1000)) { v -> edit { it.copy(shbl = v) } }
    SliderRow("Drop", r.shoff, 0f..0.04f, "%.0f".format(r.shoff * 1000)) { v -> edit { it.copy(shoff = v) } }
    TextButton(onClick = reset, enabled = !isDefault, modifier = Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Text("Reset to ${mode.title} defaults")
    }
}

/** Where the light comes from, in words: "−45° · top-left". */
private fun angleLabel(x: Float): String {
    val names = listOf("top", "top-right", "right", "bottom-right", "bottom", "bottom-left", "left", "top-left")
    val a = x.roundToInt(); val i = (((a / 45f).roundToInt() % 8) + 8) % 8
    return "${if (a > 0) "+" else ""}$a° · ${names[i]}${if (a % 45 == 0) "" else "-ish"}"
}

@Composable
private fun Group(title: String) {
    Text(title.uppercase(), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Bold, letterSpacing = 1.sp,
        color = MaterialTheme.colorScheme.tertiary, modifier = Modifier.padding(top = 20.dp, bottom = 2.dp))
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SliderRow(title: String, value: Float, range: ClosedFloatingPointRange<Float>, label: String, onChange: (Float) -> Unit) {
    Column(Modifier.padding(top = 4.dp)) {
        Row(Modifier.fillMaxWidth()) {
            Text(title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
            Text(label, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        }
        val state = remember(range) { SliderState(value = value, trackRange = range) }
        if (state.value != value) state.value = value   // Reset and mode changes move the thumb too
        val interaction = remember { MutableInteractionSource() }
        val colors = SliderDefaults.colors(inactiveTrackColor = MaterialTheme.colorScheme.outlineVariant)
        // a slim track and small thumb: these are fine adjustments, not big switches
        Slider(state = state, onValueChange = { state.value = it; onChange(it) }, modifier = Modifier.height(32.dp),
            interactionSource = interaction, colors = colors,
            thumb = { SliderDefaults.Thumb(interactionSource = interaction, colors = colors, thumbSize = DpSize(4.dp, 22.dp)) },
            track = { SliderDefaults.Track(sliderState = it, colors = colors, modifier = Modifier.height(6.dp), thumbTrackGapSize = 4.dp, drawStopIndicator = null) })
    }
}

@Composable
private fun BottomButtons(model: EditorModel, p: PrimaryActions) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    fun run(f: suspend () -> Unit) { if (!busy) { busy = true; scope.launch { try { f() } finally { busy = false } } } }
    Surface(color = MaterialTheme.colorScheme.surface, tonalElevation = 3.dp) {
        Column(Modifier.navigationBarsPadding()) {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                p.onUse?.let { use ->
                    Button(onClick = { run(use) }, enabled = !busy, modifier = Modifier.weight(1f).height(52.dp)) {
                        Icon(Icons.Outlined.Check, null); Spacer(Modifier.width(8.dp)); Text("Use this icon", fontSize = 16.sp)
                    }
                }
                p.onSave?.let { save ->
                    Button(onClick = { run(save) }, enabled = !busy, modifier = Modifier.weight(1f).height(52.dp)) {
                        Icon(Icons.Outlined.Download, null); Spacer(Modifier.width(8.dp)); Text("Save", fontSize = 16.sp)
                    }
                }
                p.onShare?.let { share ->
                    OutlinedButton(onClick = { run(share) }, enabled = !busy, modifier = Modifier.weight(1f).height(52.dp)) {
                        Icon(Icons.Outlined.Share, null); Spacer(Modifier.width(8.dp)); Text("Share", fontSize = 16.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun segColors() = SegmentedButtonDefaults.colors(
    activeContainerColor = MaterialTheme.colorScheme.primaryContainer,
    activeContentColor = MaterialTheme.colorScheme.onPrimaryContainer,
    activeBorderColor = MaterialTheme.colorScheme.outline,
    inactiveContainerColor = MaterialTheme.colorScheme.surface,
    inactiveBorderColor = MaterialTheme.colorScheme.outline,
)
