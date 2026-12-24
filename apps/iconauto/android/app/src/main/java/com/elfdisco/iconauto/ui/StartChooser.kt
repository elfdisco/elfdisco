package com.elfdisco.iconauto.ui

import android.content.Intent
import android.graphics.Bitmap
import android.provider.Settings
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.elfdisco.iconauto.core.AppIcons
import com.elfdisco.iconauto.core.CrashLog
import com.elfdisco.iconauto.core.CurrentIcon
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Small pictures already made for the grids, so scrolling back doesn't decode them again. */
private val thumbs = LruCache<String, ImageBitmap>(600)

/** A starting picture: what it's called, a small picture for the list, and how to get the full one. */
private class Choice(val key: String, val label: String, val caption: String?, val thumb: suspend () -> ImageBitmap?, val full: suspend () -> Bitmap?)

/**
 * Where to start, in order: the icon the app or folder uses now (caught from Nova's Edit box),
 * that app's own icon and every icon pack's version of it, then search across apps and every
 * installed icon pack, or a picture from Photos.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StartChooser(onPicked: (Bitmap, String) -> Unit, onPhotos: () -> Unit, onClose: () -> Unit, target: String? = null) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val apps by produceState<List<AppIcons.App>?>(null) { value = withContext(Dispatchers.IO) { AppIcons.apps(context) } }
    val packs by produceState(emptyList<AppIcons.Pack>()) { value = withContext(Dispatchers.IO) { AppIcons.packs(context) } }
    var caught by remember { mutableStateOf<CurrentIcon.Caught?>(null) }
    var serviceOn by remember { mutableStateOf(true) }
    LifecycleResumeEffect(Unit) {
        serviceOn = CurrentIcon.serviceOn(context)
        caught = CurrentIcon.latest(context)
        onPauseOrDispose {}
    }
    var query by remember { mutableStateOf("") }
    var browsing by remember { mutableStateOf<AppIcons.Pack?>(null) }
    var chosen by remember { mutableStateOf<AppIcons.App?>(null) }
    var failed by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(apps, target) { if (target != null && chosen == null) apps?.firstOrNull { it.component.packageName == target }?.let { chosen = it } }

    // the app being edited, when the caught label names one: its own icon and its pack versions come next
    val inUse = caught
    val editedApp = remember(apps, inUse) { inUse?.let { c -> apps?.firstOrNull { it.label.equals(c.label.trim(), ignoreCase = true) } } }
    val editedChoices by produceState(emptyList<Choice>(), editedApp) {
        value = editedApp?.let { app -> withContext(Dispatchers.IO) { variantChoices(context, app) } } ?: emptyList()
    }
    // search across every pack as you type, a moment after you stop
    val packHits by produceState(emptyList<AppIcons.PackIcon>(), query, packs, browsing) {
        val b = browsing
        value = when {
            b != null -> withContext(Dispatchers.IO) { AppIcons.packIcons(context, b).filter { query.isBlank() || words(query).all { w -> w in it.label.lowercase() } } }
            query.isBlank() -> emptyList()
            else -> { delay(200); withContext(Dispatchers.IO) { AppIcons.search(context, packs, query) } }
        }
    }

    fun pick(c: Choice) = scope.launch {
        val bmp = runCatching { c.full() }.onFailure { CrashLog.write(context, it) }.getOrNull()
        if (bmp != null) onPicked(bmp, c.label) else failed = c.caption ?: c.label
    }

    Column(Modifier.fillMaxSize()) {
        TopAppBar(
            title = { Text(browsing?.label ?: "Start from", style = MaterialTheme.typography.headlineSmall, color = headColor(), maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = {
                if (browsing != null) IconButton(onClick = { browsing = null; query = "" }) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Back") }
                else IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Close") }
            },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
        )
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(query, { query = it }, singleLine = true,
                placeholder = { Text(if (browsing != null) "Search this pack" else "Search", maxLines = 1) },
                leadingIcon = { Icon(Icons.Outlined.Search, null) }, modifier = Modifier.weight(1f))
            if (browsing == null) {
                Spacer(Modifier.width(10.dp))
                OutlinedButton(onClick = onPhotos, modifier = Modifier.height(56.dp)) {
                    Icon(Icons.Outlined.PhotoLibrary, null); Spacer(Modifier.width(6.dp)); Text("Photos")
                }
            }
        }
        failed?.let { Text("Couldn't open $it. Pick another.", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.padding(start = 20.dp, top = 6.dp)) }

        val list = apps
        if (list == null) { Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }; return@Column }
        LazyVerticalGrid(GridCells.Adaptive(84.dp), contentPadding = PaddingValues(12.dp), modifier = Modifier.navigationBarsPadding()) {
            if (browsing == null && query.isBlank()) {
                // 1. what's in use now, and that app's other versions
                if (inUse != null) {
                    header("In use now${if (inUse.label.isNotBlank()) " · ${inUse.label}" else ""}")
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        val now = Choice("now", inUse.label.ifBlank { "icon" }, "In use now", { inUse.bitmap.asImageBitmap() }, { inUse.bitmap })
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            items(listOf(now) + editedChoices, key = { it.key }) { c -> Tile(c, big = true) { pick(c) } }
                        }
                    }
                } else if (!serviceOn) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("Start from the icon in use now", style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                            TextButton(onClick = { context.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }) { Text("Turn on") }
                        }
                    }
                }
                // 2. browse a whole pack
                if (packs.isNotEmpty()) {
                    header("Icon packs")
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            items(packs, key = { it.packageName }) { p -> FilterChip(selected = false, onClick = { browsing = p; query = "" }, label = { Text(p.label) }) }
                        }
                    }
                }
                header("Apps")
            }
            if (browsing == null) {
                val shown = if (query.isBlank()) list else list.filter { a -> words(query).all { it in a.label.lowercase() } }
                if (query.isNotBlank() && shown.isNotEmpty()) header("Apps")
                items(shown, key = { "app:" + it.component.flattenToString() }) { app -> AppCell(app) { chosen = app } }
                if (query.isNotBlank()) header(if (packHits.isEmpty()) "Nothing in your icon packs called that" else "In your icon packs")
            }
            items(packHits, key = { "pack:" + it.pack.packageName + "/" + it.name }) { ic ->
                val c = remember(ic) { packChoice(context, ic, caption = if (browsing == null) ic.pack.label else null) }
                Tile(c, big = false) { pick(c) }
            }
        }
    }

    chosen?.let { app ->
        VariantSheet(app, onDismiss = { chosen = null }) { bmp -> chosen = null; onPicked(bmp, app.label) }
    }
}

private fun words(q: String) = q.lowercase().split(Regex("\\s+")).filter { it.isNotBlank() }

private fun LazyGridScope.header(text: String) = item(span = { GridItemSpan(maxLineSpan) }) {
    Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(start = 6.dp, top = 14.dp, bottom = 6.dp))
}

private fun packChoice(context: android.content.Context, ic: AppIcons.PackIcon, caption: String?) = Choice(
    key = ic.pack.packageName + "/" + ic.name, label = ic.label, caption = caption,
    thumb = { thumbs.get(ic.pack.packageName + "/" + ic.name) ?: withContext(Dispatchers.IO) {
        AppIcons.load(context, ic)?.let { AppIcons.thumbnail(it).asImageBitmap() }?.also { thumbs.put(ic.pack.packageName + "/" + ic.name, it) } } },
    full = { withContext(Dispatchers.Default) { AppIcons.load(context, ic)?.let { AppIcons.bitmap(it) } } },
)

/** The app's own icon and every installed icon pack's version of it. */
private fun variantChoices(context: android.content.Context, app: AppIcons.App) = AppIcons.variants(context, app).map { v ->
    Choice(app.component.flattenToString() + "#" + v.label, app.label, v.label,
        thumb = { withContext(Dispatchers.IO) { AppIcons.thumbnail(v.drawable).asImageBitmap() } },
        full = { withContext(Dispatchers.Default) { AppIcons.bitmap(v.drawable) } })
}

/** A starting picture on a dark tile (so white line-art packs show up), cut to the Apple shape it will become. */
@Composable
private fun Tile(c: Choice, big: Boolean, onClick: () -> Unit) {
    val img by produceState<ImageBitmap?>(null, c.key) { value = runCatching { c.thumb() }.getOrNull() }
    val side = if (big) 84.dp else 64.dp
    Column(Modifier.width(side + 12.dp).clip(RoundedCornerShape(14.dp)).clickable(onClick = onClick).padding(vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(side).clip(RoundedCornerShape(16.dp)).background(Color(0xFF2A2B33)), contentAlignment = Alignment.Center) {
            img?.let { Image(it, c.label, filterQuality = FilterQuality.High, modifier = Modifier.size(side * 0.8f).clip(RoundedCornerShape(22))) }
        }
        Spacer(Modifier.height(4.dp))
        // pack search results: the icon's name, then the pack it's from
        val first = if (!big && c.caption != null) c.label else c.caption ?: c.label
        val second = if (!big && c.caption != null) c.caption else null
        Text(first, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
            fontWeight = if (big && c.key == "now") FontWeight.SemiBold else FontWeight.Normal, modifier = Modifier.padding(horizontal = 2.dp))
        if (second != null) Text(second, fontSize = 10.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center, modifier = Modifier.padding(horizontal = 2.dp))
    }
}

@Composable
private fun AppCell(app: AppIcons.App, onClick: () -> Unit) {
    val icon by produceState<ImageBitmap?>(null, app) {
        value = withContext(Dispatchers.IO) { runCatching { AppIcons.thumbnail(app.icon(), 144).asImageBitmap() }.getOrNull() }
    }
    Column(Modifier.clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(52.dp)) { icon?.let { Image(it, null, filterQuality = FilterQuality.High, modifier = Modifier.fillMaxSize().clip(RoundedCornerShape(22))) } }
        Spacer(Modifier.height(6.dp))
        Text(app.label, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp))
    }
}

/** The app's own icon and every installed icon pack's version of it; tap one to edit it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VariantSheet(app: AppIcons.App, onDismiss: () -> Unit, onPick: (Bitmap) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var choices by remember { mutableStateOf<List<Choice>?>(null) }
    var failed by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(app) { choices = withContext(Dispatchers.IO) { variantChoices(context, app) } }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp)) {
            Text(app.label, style = MaterialTheme.typography.titleLarge)
            Text(when {
                choices == null -> "Looking in your icon packs…"
                failed != null -> "Couldn't open the $failed picture. Pick another:"
                choices!!.size == 1 -> "No installed icon pack has this app. Start from its own icon:"
                else -> "Pick one to start from:"
            }, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 4.dp, bottom = 14.dp))
            val list = choices
            if (list == null) CircularProgressIndicator(Modifier.padding(8.dp))
            else LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                items(list, key = { it.key }) { c ->
                    Tile(c, big = true) {
                        scope.launch {
                            val bmp = runCatching { c.full() }.onFailure { CrashLog.write(context, it) }.getOrNull()
                            if (bmp != null) onPick(bmp) else failed = c.caption
                        }
                    }
                }
            }
        }
    }
}
