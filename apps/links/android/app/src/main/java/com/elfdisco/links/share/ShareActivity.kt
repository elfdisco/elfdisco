package com.elfdisco.links.share

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.elfdisco.links.data.LinkText
import com.elfdisco.links.data.LinksRepository
import com.elfdisco.links.data.LinksRepository.Status
import com.elfdisco.links.data.ShortLink
import com.elfdisco.links.ui.LinkResult
import com.elfdisco.links.ui.LinksTheme
import com.elfdisco.links.ui.Message
import com.elfdisco.links.ui.SignInForm
import com.elfdisco.links.ui.Spinner
import com.elfdisco.links.ui.pauseThen
import com.elfdisco.links.ui.repo
import kotlinx.coroutines.launch

/**
 * "Share → elfdisco" from any app (or "elfdisco" in the text-selection menu): a sheet slides up over
 * that app, makes the short link straight away, and offers Copy or Share. Nothing else opens.
 */
class ShareActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val shared = sharedText(intent)
        setContent { LinksTheme { ShareSheet(LinkText.firstLink(shared), onClose = ::finishQuietly) } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // shared again while the sheet is up: start over with the new link
        setIntent(intent); recreate()
    }

    private fun sharedText(i: Intent): String? = when (i.action) {
        Intent.ACTION_SEND -> i.getStringExtra(Intent.EXTRA_TEXT)
        Intent.ACTION_PROCESS_TEXT -> i.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
        else -> null
    }

    private fun finishQuietly() {
        finish()
        @Suppress("DEPRECATION") overridePendingTransition(0, 0)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ShareSheet(link: String?, onClose: () -> Unit) {
    val sheet = rememberBottomSheetState(SheetValue.Hidden, enabledValues = setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    val close: () -> Unit = { scope.launch { sheet.hide() }.invokeOnCompletion { onClose() } }

    ModalBottomSheet(onDismissRequest = onClose, sheetState = sheet) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 20.dp).navigationBarsPadding().imePadding()) {
            if (link == null) NothingToShorten(close) else Shorten(link, close)
        }
    }
}

@Composable
private fun Shorten(destination: String, close: () -> Unit) {
    val repo = repo()
    val state by repo.state.collectAsStateWithLifecycle()

    when (val s = state.status) {
        Status.Starting -> Working(destination)
        Status.SignedOut -> SignInForm("Sign in to shorten this")
        Status.NoAccess -> Problem("Short links aren't switched on", "for ${state.email ?: "this account"}", close)
        is Status.Failed -> Problem("Couldn't reach elfdisco", s.message, close)
        Status.Ready -> Make(destination, state, close)
    }
}

/** Makes the link as soon as the sheet is up (once per share), then shows what you can do with it. */
@Composable
private fun Make(destination: String, state: LinksRepository.State, close: () -> Unit) {
    val repo = repo()
    val scope = rememberCoroutineScope()
    var attempt by remember { mutableIntStateOf(0) }
    var made by remember { mutableStateOf<LinksRepository.Made?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(attempt) {
        error = null
        runCatching { repo.shorten(destination) }.onSuccess { made = it }.onFailure { error = it.message }
    }

    val m = made
    run {
        when {
            m != null -> {
                var link by remember(m.link.id) { mutableStateOf<ShortLink>(m.link) }
                LinkResult(
                    link = link, state = state,
                    note = if (m.reused) "You've shortened this before" else null,
                    onCopied = { scope.launch { pauseThen { close() } } },
                    onShared = { close() },
                    onRenamed = { link = it; made = m.copy(link = it) },
                )
            }
            error != null -> Column {
                Text("Couldn't shorten that", style = MaterialTheme.typography.headlineSmall)
                Text(LinkText.pretty(destination), color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
                Message(error!!)
                Spacer(Modifier.height(18.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(onClick = close, modifier = Modifier.weight(1f).height(52.dp)) { Text("Close") }
                    Button(onClick = { attempt++ }, modifier = Modifier.weight(1f).height(52.dp)) { Text("Try again") }
                }
            }
            else -> Working(destination)
        }
    }
}

@Composable
private fun Working(destination: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 18.dp), verticalAlignment = Alignment.CenterVertically) {
        Spinner()
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text("Shortening", style = MaterialTheme.typography.titleLarge)
            Text(LinkText.pretty(destination), color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun NothingToShorten(close: () -> Unit) = Problem("Nothing to shorten", "There's no web link in what you shared.", close)

@Composable
private fun Problem(title: String, detail: String, close: () -> Unit) {
    Column {
        Text(title, style = MaterialTheme.typography.headlineSmall)
        Text(detail, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 4.dp))
        Spacer(Modifier.height(18.dp))
        OutlinedButton(onClick = close, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Close") }
    }
}
