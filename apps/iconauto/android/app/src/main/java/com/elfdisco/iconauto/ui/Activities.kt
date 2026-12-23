package com.elfdisco.iconauto.ui

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.core.content.FileProvider
import com.elfdisco.iconauto.core.IconRenderer

/** The app: open an icon (or receive one from Share / Open with), adjust, save or share. */
class MainActivity : ComponentActivity() {
    private val model: EditorModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) incoming(intent)?.let(model::open)
        val actions = PrimaryActions(
            title = "IconAuto",
            onSave = {
                model.final()?.let { bmp ->
                    runCatching { IconRenderer.saveToPictures(this, bmp, model.fileName()) }
                        .onSuccess { message("Saved to Pictures/IconAuto") }
                        .onFailure { message(it.message ?: "Couldn't save.") }
                }
            },
            onShare = {
                model.final()?.let { bmp ->
                    val file = IconRenderer.cacheFile(this, bmp, model.fileName())
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val send = Intent(Intent.ACTION_SEND).setType("image/png").putExtra(Intent.EXTRA_STREAM, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).apply { clipData = ClipData.newRawUri(file.name, uri) }
                    startActivity(Intent.createChooser(send, null))
                }
            },
            onUse = null,
        )
        this.actions = actions
        setContent { IconAutoTheme { EditorScreen(model, actions) } }
    }

    private lateinit var actions: PrimaryActions
    private fun message(m: String) { actions.message.value = m }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        incoming(intent)?.let(model::open)
    }

    private fun incoming(i: Intent): Uri? = when (i.action) {
        Intent.ACTION_SEND -> if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                              else @Suppress("DEPRECATION") i.getParcelableExtra(Intent.EXTRA_STREAM)
        Intent.ACTION_VIEW -> i.data
        else -> null
    }
}

/**
 * Opened by a launcher's "change icon → choose image" (Nova, Lawnchair and others): choose the
 * source, adjust it, and "Use this icon" hands the finished icon straight back to the launcher.
 */
class PickActivity : ComponentActivity() {
    private val model: EditorModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setResult(Activity.RESULT_CANCELED)
        val actions = PrimaryActions(
            title = "Choose icon",
            onSave = null, onShare = null,
            onUse = {
                model.final()?.let { bmp ->
                    val file = IconRenderer.cacheFile(this, bmp, model.fileName())
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val result = Intent().setDataAndType(uri, "image/png").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        .apply { clipData = ClipData.newRawUri(file.name, uri) }
                    setResult(Activity.RESULT_OK, result)
                    finish()
                }
            },
        )
        setContent { IconAutoTheme { EditorScreen(model, actions) } }
        // straight into the photo picker: choosing the source is always the first step here
        if (savedInstanceState == null) firstPick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    }

    private val firstPick = registerForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) model.open(uri) else if (model.state.value.source == null) finish()
    }
}
