package com.elfdisco.links.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.Toast
import androidx.compose.animation.AnimatedContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.elfdisco.links.LinksApp
import com.elfdisco.links.share.ShareActivity
import com.elfdisco.links.data.LinkText
import com.elfdisco.links.data.LinksRepository
import com.elfdisco.links.data.ShortLink
import com.elfdisco.links.data.SlugStatus
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun repo(): LinksRepository = (LocalContext.current.applicationContext as LinksApp).links

// ---------- copy & share ----------

fun copyLink(context: Context, url: String) {
    val cm = context.getSystemService(ClipboardManager::class.java)
    cm.setPrimaryClip(ClipData.newPlainText("Short link", url))
    // Android 13+ shows its own "Copied" confirmation; earlier versions get ours
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) Toast.makeText(context, "Copied", Toast.LENGTH_SHORT).show()
}

fun shareLink(context: Context, url: String, title: String? = null) {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(Intent.EXTRA_TEXT, url)
        title?.let { putExtra(Intent.EXTRA_TITLE, it) }
    }
    val chooser = Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    // it's already short: don't offer elfdisco itself as somewhere to send it
    chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(context, ShareActivity::class.java)))
    context.startActivity(chooser)
}

// ---------- the short link itself, big ----------

@Composable
fun ShortLinkText(host: String, slug: String, modifier: Modifier = Modifier) {
    Text(
        buildAnnotatedString {
            withStyle(SpanStyle(color = MaterialTheme.colorScheme.onSurfaceVariant)) { append("$host/") }
            withStyle(SpanStyle(color = MaterialTheme.colorScheme.primary)) { append(slug) }
        },
        style = MaterialTheme.typography.headlineSmall,
        // shrink to keep the link on one line where possible; very long names wrap at the slash
        maxLines = 2,
        autoSize = TextAutoSize.StepBased(minFontSize = 15.sp, maxFontSize = 24.sp, stepSize = 1.sp),
        modifier = modifier,
    )
}

/**
 * A made link with what you can do with it: Copy, Share, and (if the plan allows) Change name.
 * Used by the share sheet and by the main screen, so both feel the same.
 */
@Composable
fun LinkResult(
    link: ShortLink,
    state: LinksRepository.State,
    onCopied: () -> Unit,
    onShared: () -> Unit,
    onRenamed: (ShortLink) -> Unit,
    note: String? = null,
    extra: (@Composable () -> Unit)? = null,
) {
    val context = LocalContext.current
    var renaming by rememberSaveable(link.id) { mutableStateOf(false) }
    var copied by remember(link.id) { mutableStateOf(false) }

    AnimatedContent(renaming, label = "rename") { isRenaming ->
        Column(Modifier.fillMaxWidth()) {
            if (isRenaming) {
                RenameForm(link, state, onDone = { renaming = false; it?.let(onRenamed) })
            } else {
                ShortLinkText(state.host(link), link.slug)
                Text(
                    link.title ?: LinkText.pretty(link.destination),
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
                note?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.tertiary, modifier = Modifier.padding(top = 6.dp)) }
                Spacer(Modifier.height(18.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(
                        onClick = { copyLink(context, state.url(link)); copied = true; onCopied() },
                        modifier = Modifier.weight(1f).height(52.dp),
                    ) { ButtonContent(if (copied) Icons.Outlined.Check else Icons.Outlined.ContentCopy, if (copied) "Copied" else "Copy") }
                    OutlinedButton(
                        onClick = { shareLink(context, state.url(link), link.title); onShared() },
                        modifier = Modifier.weight(1f).height(52.dp),
                    ) { ButtonContent(Icons.Outlined.Share, "Share") }
                }
                if (state.canChooseName || extra != null) {
                    Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.Center) {
                        if (state.canChooseName) {
                            TextButton(onClick = { renaming = true }) { ButtonContent(Icons.Outlined.Edit, "Change name", small = true) }
                        }
                        extra?.invoke()
                    }
                }
            }
        }
    }
}

@Composable
fun ButtonContent(icon: ImageVector, label: String, small: Boolean = false) {
    Icon(icon, contentDescription = null, modifier = Modifier.size(if (small) 18.dp else 20.dp))
    Spacer(Modifier.width(8.dp))
    Text(label, fontSize = if (small) 14.sp else 16.sp)
}

@Composable
private fun RenameForm(link: ShortLink, state: LinksRepository.State, onDone: (ShortLink?) -> Unit) {
    val repo = repo()
    val scope = rememberCoroutineScope()
    var name by rememberSaveable { mutableStateOf(link.slug) }
    var check by remember { mutableStateOf<SlugStatus?>(null) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val unchanged = name == link.slug
    val save = {
        if (unchanged) onDone(null)
        else if (!busy && check?.ok != false) {
            busy = true; error = null
            scope.launch {
                runCatching { repo.rename(link, name) }
                    .onSuccess { onDone(it) }
                    .onFailure { error = it.message; busy = false }
            }
        }
    }
    Column {
        Text("Change name", style = MaterialTheme.typography.titleLarge)
        Spacer(Modifier.height(12.dp))
        NameField(state.defaultHost, name, { name = it; error = null }, check, autoFocus = true, onDone = { save() })
        LiveNameCheck(name, skip = unchanged) { check = it }
        if (link.clickCount > 0 && !unchanged) {
            Message("${state.label(link)} will stop working.", warn = true)
        }
        error?.let { Message(it) }
        Spacer(Modifier.height(16.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedButton(onClick = { onDone(null) }, modifier = Modifier.weight(1f).height(52.dp)) { Text("Cancel") }
            Button(onClick = { save() }, enabled = !busy && name.isNotEmpty() && check?.ok != false, modifier = Modifier.weight(1f).height(52.dp)) {
                if (busy) Spinner(small = true) else Text("Save")
            }
        }
    }
}

// ---------- fields ----------

/** "elfdisco.com/" fixed in front, the name typed after it, with the live availability check underneath. */
@Composable
fun NameField(
    host: String, value: String, onChange: (String) -> Unit, check: SlugStatus?,
    autoFocus: Boolean = false, onDone: () -> Unit = {}, placeholder: String? = null,
) {
    val focus = remember { FocusRequester() }
    OutlinedTextField(
        value = value,
        onValueChange = { onChange(LinkText.tidyName(it).take(64)) },
        prefix = { Text("$host/", color = MaterialTheme.colorScheme.onSurfaceVariant) },
        placeholder = placeholder?.let { { Text(it) } },
        singleLine = true,
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false,
            keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { onDone() }),
        supportingText = if (value.isNotEmpty() && check != null) {
            { CheckLine(check) }
        } else null,
        isError = value.isNotEmpty() && check?.ok == false,
        modifier = Modifier.fillMaxWidth().focusRequester(focus),
    )
    if (autoFocus) LaunchedEffect(Unit) { focus.requestFocus() }
}

@Composable
private fun CheckLine(s: SlugStatus) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(if (s.ok) Icons.Outlined.Check else Icons.Outlined.Close, null, Modifier.size(16.dp),
            tint = if (s.ok) MaterialTheme.colorScheme.secondary else MaterialTheme.colorScheme.error)
        Spacer(Modifier.width(6.dp))
        Text(if (s.ok) "Available" else s.message, color = if (s.ok) MaterialTheme.colorScheme.secondary else MaterialTheme.colorScheme.error)
    }
}

/** Asks the server whether a name is free, a moment after typing stops. */
@Composable
fun LiveNameCheck(name: String, skip: Boolean = false, onResult: (SlugStatus?) -> Unit) {
    val repo = repo()
    LaunchedEffect(name, skip) {
        if (name.isEmpty() || skip) { onResult(null); return@LaunchedEffect }
        delay(250)
        onResult(repo.nameStatus(name))
    }
}

@Composable
fun Message(text: String, warn: Boolean = false) {
    Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.Top) {
        Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(18.dp).padding(top = 1.dp),
            tint = if (warn) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.error)
        Spacer(Modifier.width(8.dp))
        Text(text, color = if (warn) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
fun Spinner(small: Boolean = false) {
    CircularProgressIndicator(
        Modifier.size(if (small) 20.dp else 32.dp), strokeWidth = if (small) 2.dp else 3.dp,
        color = if (small) ButtonDefaults.buttonColors().contentColor else MaterialTheme.colorScheme.primary,
    )
}

// ---------- sign in ----------

@Composable
fun SignInForm(title: String = "Sign in to elfdisco") {
    val repo = repo()
    val scope = rememberCoroutineScope()
    var email by rememberSaveable { mutableStateOf("") }
    val password = rememberTextFieldState()
    val pw = password.text.toString()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val pwFocus = remember { FocusRequester() }
    val go = {
        if (!busy && email.isNotBlank() && pw.isNotEmpty()) {
            busy = true; error = null
            scope.launch {
                runCatching { repo.signIn(email, pw) }.onFailure { error = it.message; busy = false }
            }
        }
    }
    Column {
        Text(title, style = MaterialTheme.typography.headlineSmall)
        Spacer(Modifier.height(16.dp))
        OutlinedTextField(
            email, { email = it; error = null }, label = { Text("Email") }, singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onNext = { pwFocus.requestFocus() }),
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(10.dp))
        OutlinedSecureTextField(
            state = password, label = { Text("Password") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
            onKeyboardAction = { go() },
            modifier = Modifier.fillMaxWidth().focusRequester(pwFocus),
        )
        error?.let { Message(it) }
        Spacer(Modifier.height(16.dp))
        Button(onClick = { go() }, enabled = !busy && email.isNotBlank() && pw.isNotEmpty(), modifier = Modifier.fillMaxWidth().height(52.dp)) {
            if (busy) Spinner(small = true) else Text("Sign in", fontSize = 16.sp)
        }
    }
}

/** Closes after a short pause, so a "Copied" tick can be seen first. */
suspend fun pauseThen(ms: Long = 650, action: () -> Unit) { delay(ms); action() }
