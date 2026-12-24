package com.elfdisco.iconauto.ui

import android.app.Activity
import android.content.ClipData
import android.content.ComponentName
import android.graphics.Bitmap
import android.util.Log
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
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
 * Opened by a launcher to change one app's icon: as an icon pack's picker (Nova: Edit → tap the
 * icon → IconAuto in the list; also launchers that use the ADW pick-icon request) or as a
 * "choose image" app (Nova's Gallery apps). It opens on the list of apps, or straight on the app
 * if the launcher says which one; pick its own icon or an icon pack's version (or a picture),
 * adjust it, and "Use this icon" hands the finished icon back to the launcher, which applies it.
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
                    // a file for "choose image" launchers, and one picture in the reply for icon-pack
                    // pickers (Nova reads "icon"). The whole reply must stay well under 1 MB or it
                    // never arrives: 288 px is 330 KB.
                    val small = Bitmap.createScaledBitmap(bmp, 288, 288, true)
                    val result = Intent().setDataAndType(uri, "image/png").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        .putExtra("icon", small).putExtra(Intent.EXTRA_STREAM, uri)
                        .apply { clipData = ClipData.newRawUri(file.name, uri) }
                    Log.i("IconAuto", "returning icon ${small.width}x${small.height} and $uri to ${callingPackage ?: "?"} for ${intent.action}")
                    setResult(Activity.RESULT_OK, result)
                    finish()
                }
            },
            onCancel = { finish() },
        )
        setContent { IconAutoTheme { EditorScreen(model, actions, startWithChooser = true, target = targetPackage(intent)) } }
    }

    /** Some launchers say which app they are changing; look for a component or package among the extras. */
    @Suppress("DEPRECATION")
    private fun targetPackage(i: Intent): String? {
        val extras = i.extras ?: return null
        Log.i("IconAuto", "opened by ${callingPackage ?: "?"} with ${i.action}, extras: " + extras.keySet().joinToString { "$it=${extras.get(it)}" })
        for (key in extras.keySet()) {
            when (val v = extras.get(key)) {
                is ComponentName -> return v.packageName
                is Intent -> v.component?.let { return it.packageName }
                is String -> if (v != packageName && runCatching { packageManager.getPackageInfo(v.substringBefore('/'), 0) }.isSuccess) return v.substringBefore('/')
            }
        }
        return null
    }
}
