package com.elfdisco.iconauto.ui

import android.graphics.Bitmap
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
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.drawable.toBitmap
import android.graphics.BitmapFactory
import androidx.compose.material3.HorizontalDivider
import com.elfdisco.iconauto.core.AppIcons
import com.elfdisco.iconauto.core.CrashLog
import com.elfdisco.iconauto.core.History
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Where to start: any app on the phone (its own icon, or an installed icon pack's version of it),
 * or a picture from Photos.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StartChooser(onPicked: (Bitmap, String, AppIcons.App) -> Unit, onPhotos: () -> Unit, onClose: () -> Unit,
                 onReopen: (History.Entry) -> Unit = {}, target: String? = null) {
    val context = LocalContext.current
    val made by produceState<List<Pair<History.Entry, ImageBitmap>>>(emptyList()) {
        value = withContext(Dispatchers.IO) {
            History.list(context).mapNotNull { e -> runCatching { e to BitmapFactory.decodeFile(e.result.path).asImageBitmap() }.getOrNull() }
        }
    }
    val apps by produceState<List<AppIcons.App>?>(null) { value = withContext(Dispatchers.IO) { AppIcons.apps(context) } }
    var query by remember { mutableStateOf("") }
    var chosen by remember { mutableStateOf<AppIcons.App?>(null) }
    // a launcher that says which app it is changing goes straight to that app's icons
    LaunchedEffect(apps, target) { if (target != null && chosen == null) apps?.firstOrNull { it.component.packageName == target }?.let { chosen = it } }

    Column(Modifier.fillMaxSize()) {
        TopAppBar(
            title = { Text("Start from", style = MaterialTheme.typography.headlineSmall, color = headColor()) },
            navigationIcon = { IconButton(onClick = onClose) { Icon(Icons.Outlined.Close, "Close") } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
        )
        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(query, { query = it }, singleLine = true, placeholder = { Text("Search apps") },
                leadingIcon = { Icon(Icons.Outlined.Search, null) }, modifier = Modifier.weight(1f))
            Spacer(Modifier.width(10.dp))
            OutlinedButton(onClick = onPhotos, modifier = Modifier.height(56.dp)) {
                Icon(Icons.Outlined.PhotoLibrary, null); Spacer(Modifier.width(6.dp)); Text("Photos")
            }
        }
        // icons made with IconAuto before (for apps and folders alike), newest first: the quickest way back to the one in use
        if (made.isNotEmpty() && query.isBlank()) {
            Text("Made with IconAuto", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(start = 20.dp, top = 14.dp, bottom = 6.dp))
            LazyRow(contentPadding = PaddingValues(horizontal = 14.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                items(made, key = { it.first.dir.name }) { (e, img) ->
                    Column(Modifier.width(84.dp).clip(RoundedCornerShape(12.dp)).clickable { onReopen(e) }.padding(vertical = 6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        Image(img, e.name, filterQuality = FilterQuality.High, modifier = Modifier.size(60.dp))
                        Spacer(Modifier.height(4.dp))
                        Text(e.name.replace('-', ' '), fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 4.dp))
                    }
                }
            }
            HorizontalDivider(Modifier.padding(top = 8.dp), color = MaterialTheme.colorScheme.outlineVariant)
        }
        val list = apps
        if (list == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        } else {
            val shown = if (query.isBlank()) list else list.filter { it.label.contains(query.trim(), ignoreCase = true) }
            LazyVerticalGrid(GridCells.Adaptive(84.dp), contentPadding = PaddingValues(12.dp), modifier = Modifier.navigationBarsPadding()) {
                items(shown, key = { it.component.flattenToString() }) { app ->
                    AppCell(app) { chosen = app }
                }
            }
        }
    }

    chosen?.let { app ->
        VariantSheet(app, onDismiss = { chosen = null }) { bmp ->
            chosen = null
            onPicked(bmp, app.label, app)
        }
    }
}

@Composable
private fun AppCell(app: AppIcons.App, onClick: () -> Unit) {
    val icon by produceState<ImageBitmap?>(null, app) {
        value = withContext(Dispatchers.IO) { runCatching { app.icon().toBitmap(144, 144).asImageBitmap() }.getOrNull() }
    }
    Column(Modifier.clip(RoundedCornerShape(12.dp)).clickable(onClick = onClick).padding(vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(52.dp)) { icon?.let { Image(it, null, filterQuality = FilterQuality.High, modifier = Modifier.fillMaxSize()) } }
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
    var variants by remember { mutableStateOf<List<Pair<AppIcons.Variant, ImageBitmap>>?>(null) }
    var failed by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(app) {
        variants = withContext(Dispatchers.IO) {
            AppIcons.variants(context, app).mapNotNull { v -> runCatching { v to AppIcons.thumbnail(v.drawable).asImageBitmap() }.getOrNull() }
        }
    }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 28.dp)) {
            Text(app.label, style = MaterialTheme.typography.titleLarge)
            Text(when (val v = variants) {
                null -> "Looking in your icon packs…"
                else if failed != null -> "Couldn't open the $failed picture. Pick another:"
                else -> if (v.size == 1) "No installed icon pack has this app. Start from its own icon:" else "Pick one to start from:"
            }, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 4.dp, bottom = 14.dp))
            val v = variants
            if (v == null) CircularProgressIndicator(Modifier.padding(8.dp))
            else LazyRow(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                items(v) { (variant, img) ->
                    Column(Modifier.width(96.dp).clip(RoundedCornerShape(14.dp)).clickable {
                        scope.launch {
                            // a pack can hold pictures that won't load; say so rather than close the app
                            val bmp = withContext(Dispatchers.Default) { runCatching { AppIcons.bitmap(variant.drawable) }.onFailure { CrashLog.write(context, it) }.getOrNull() }
                            if (bmp != null) onPick(bmp) else failed = variant.label
                        }
                    }.padding(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        // on a dark tile, so white line-art packs show up too
                        Box(Modifier.size(84.dp).clip(RoundedCornerShape(16.dp)).background(Color(0xFF2A2B33)), contentAlignment = Alignment.Center) {
                            // shown in the Apple shape it will be cut to
                            Image(img, variant.label, filterQuality = FilterQuality.High, modifier = Modifier.size(68.dp).clip(RoundedCornerShape(22)))
                        }
                        Spacer(Modifier.height(6.dp))
                        Text(variant.label, fontSize = 12.sp, maxLines = 2, textAlign = TextAlign.Center, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
