package com.elfdisco.links.ui

import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.elfdisco.links.data.Config
import com.elfdisco.links.data.LinkText
import com.elfdisco.links.data.LinksRepository
import com.elfdisco.links.data.LinksRepository.Status
import com.elfdisco.links.data.ShortLink
import com.elfdisco.links.data.SlugStatus
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent { LinksTheme { MainScreen() } }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MainScreen() {
    val repo = repo()
    val state by repo.state.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    var open by remember { mutableStateOf<Pair<ShortLink, String?>?>(null) }   // link + note

    // coming back to the app: fresh click counts
    LifecycleEventEffect(Lifecycle.Event.ON_START) { if (repo.state.value.status == Status.Ready) scope.launch { repo.refresh() } }

    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        topBar = {
            TopAppBar(
                title = { Text("Links", style = MaterialTheme.typography.headlineLarge, color = headColor()) },
                actions = { if (state.status != Status.SignedOut && state.status != Status.Starting) Overflow(state, repo) },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
            )
        },
    ) { pad ->
        Box(Modifier.fillMaxSize().padding(pad)) {
            when (val s = state.status) {
                Status.Starting -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { Spinner() }
                Status.SignedOut -> Centered { SignInForm() }
                Status.NoAccess -> Centered {
                    Text("Short links aren't switched on", style = MaterialTheme.typography.headlineSmall)
                    Text("for ${state.email ?: "this account"}", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.height(16.dp))
                    OutlinedButton(onClick = { repo.signOut() }, modifier = Modifier.fillMaxWidth()) { Text("Sign out") }
                }
                is Status.Failed -> Centered {
                    Text("Couldn't load your links", style = MaterialTheme.typography.headlineSmall)
                    Text(s.message, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.height(16.dp))
                    Button(onClick = { scope.launch { repo.refresh() } }, modifier = Modifier.fillMaxWidth()) { Text("Try again") }
                }
                Status.Ready -> PullToRefreshBox(
                    isRefreshing = refreshing,
                    onRefresh = { scope.launch { refreshing = true; repo.refresh(); refreshing = false } },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    LazyColumn(
                        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 32.dp),
                        modifier = Modifier.fillMaxSize().imePadding(),
                    ) {
                        item { Composer(state) { made -> open = made.link to if (made.reused) "You've shortened this before" else null } }
                        item { ListHeader(state.recents.size) }
                        if (state.recents.isEmpty()) item {
                            Text("Nothing shortened yet", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.fillMaxWidth().padding(vertical = 36.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                        }
                        items(state.recents, key = { it.id }) { link -> LinkRow(link, state) { open = link to null } }
                    }
                }
            }
        }
    }

    open?.let { (link, note) ->
        val sheet = rememberBottomSheetState(SheetValue.Hidden, enabledValues = setOf(SheetValue.Hidden, SheetValue.Expanded))
        val context = LocalContext.current
        val current = state.recents.firstOrNull { it.id == link.id } ?: link
        val dismiss: () -> Unit = { scope.launch { sheet.hide() }.invokeOnCompletion { open = null } }
        ModalBottomSheet(onDismissRequest = { open = null }, sheetState = sheet) {
            Box(Modifier.padding(horizontal = 24.dp).padding(bottom = 20.dp).navigationBarsPadding().imePadding()) {
                LinkResult(
                    link = current, state = state, note = note,
                    onCopied = { scope.launch { pauseThen { dismiss() } } },
                    onShared = { dismiss() },
                    onRenamed = { open = it to null },
                    extra = {
                        TextButton(onClick = {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("${Config.DASHBOARD_URL}?open=${current.id}")))
                        }) { ButtonContent(Icons.AutoMirrored.Outlined.OpenInNew, "Stats", small = true) }
                    },
                )
            }
        }
    }
}

@Composable
private fun Centered(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize().imePadding(), contentAlignment = Alignment.Center) {
        Card(
            colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
            shape = RoundedCornerShape(20.dp),
            modifier = Modifier.padding(16.dp).widthIn(max = 460.dp).fillMaxWidth(),
        ) { Column(Modifier.padding(22.dp)) { content() } }
    }
}

@Composable
private fun Overflow(state: LinksRepository.State, repo: LinksRepository) {
    var shown by remember { mutableStateOf(false) }
    val context = LocalContext.current
    Box {
        IconButton(onClick = { shown = true }) { Icon(Icons.Outlined.MoreVert, "More") }
        DropdownMenu(expanded = shown, onDismissRequest = { shown = false }) {
            state.email?.let { DropdownMenuItem(text = { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant) }, onClick = {}, enabled = false) }
            state.account?.let { a ->
                val left = a.linksLeft
                DropdownMenuItem(text = { Text("${a.plan?.name ?: ""} plan" + (left?.let { " · $it left this month" } ?: "")) }, onClick = {}, enabled = false)
            }
            HorizontalDivider()
            DropdownMenuItem(text = { Text("Open dashboard") }, onClick = {
                shown = false; context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(Config.DASHBOARD_URL)))
            })
            DropdownMenuItem(text = { Text("Sign out") }, onClick = { shown = false; repo.signOut() })
        }
    }
}

/** Paste a link, optionally name it, Shorten. The result opens in the same sheet as sharing does. */
@Composable
private fun Composer(state: LinksRepository.State, onMade: (LinksRepository.Made) -> Unit) {
    val repo = repo()
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var url by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var check by remember { mutableStateOf<SlugStatus?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val canGo = !busy && url.isNotBlank() && (name.isEmpty() || check?.ok != false)

    val go = {
        if (canGo) {
            busy = true; error = null
            scope.launch {
                runCatching { repo.shorten(url, name) }
                    .onSuccess { url = ""; name = ""; check = null; onMade(it) }
                    .onFailure { error = it.message }
                busy = false
            }
        }
    }

    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        shape = RoundedCornerShape(18.dp),
        elevation = CardDefaults.cardElevation(defaultElevation = 1.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(14.dp)) {
            OutlinedTextField(
                value = url, onValueChange = { url = it; error = null },
                placeholder = { Text("Paste a link") }, singleLine = true,
                trailingIcon = {
                    IconButton(onClick = {
                        // reading only when you tap: Android shows its own "pasted" notice
                        val clip = context.getSystemService(ClipboardManager::class.java).primaryClip
                        val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
                        val found = LinkText.firstLink(text)
                        if (found != null) { url = found; error = null } else error = "There's no link on the clipboard."
                    }) { Icon(Icons.Outlined.ContentPaste, "Paste") }
                },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = if (state.canChooseName) ImeAction.Next else ImeAction.Go, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onGo = { go() }),
                modifier = Modifier.fillMaxWidth(),
            )
            if (state.canChooseName) {
                Spacer(Modifier.height(8.dp))
                NameField(state.defaultHost, name, { name = it; error = null }, check, placeholder = "random", onDone = { go() })
                LiveNameCheck(name) { check = it }
            }
            error?.let { Message(it) }
            Spacer(Modifier.height(12.dp))
            Button(onClick = { go() }, enabled = canGo, modifier = Modifier.fillMaxWidth().height(52.dp)) {
                if (busy) Spinner(small = true) else Text("Shorten")
            }
            state.account?.linksLeft?.let {
                Text(if (it == 0) "This month's links are used up" else "$it link${if (it == 1) "" else "s"} left this month",
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(top = 10.dp, start = 4.dp))
            }
        }
    }
}

@Composable
private fun ListHeader(count: Int) {
    Row(Modifier.fillMaxWidth().padding(top = 28.dp, bottom = 10.dp, start = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text("Your links", style = MaterialTheme.typography.titleLarge, color = headColor())
        if (count > 0) {
            Spacer(Modifier.width(8.dp))
            Text("$count", color = MaterialTheme.colorScheme.tertiary, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.labelMedium)
        }
        Spacer(Modifier.width(12.dp))
        HorizontalDivider(Modifier.weight(1f), color = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable
private fun LinkRow(link: ShortLink, state: LinksRepository.State, onOpen: () -> Unit) {
    val context = LocalContext.current
    Card(
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        shape = RoundedCornerShape(14.dp),
        elevation = CardDefaults.cardElevation(defaultElevation = 1.dp),
        modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp),
    ) {
        Row(Modifier.clickable(onClick = onOpen).padding(start = 16.dp, end = 6.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("${state.host(link)}/", color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                    Text(link.slug, color = if (link.isActive) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                        fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (!link.isActive) Text("  OFF", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Text(link.title ?: LinkText.pretty(link.destination), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Column(horizontalAlignment = Alignment.End, modifier = Modifier.padding(horizontal = 8.dp)) {
                Text("${link.clickCount}", style = MaterialTheme.typography.titleLarge)
                Text(if (link.clickCount == 1L) "click" else "clicks", style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            IconButton(onClick = { copyLink(context, state.url(link)) }) {
                Icon(Icons.Outlined.ContentCopy, "Copy ${state.label(link)}", Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}
