package com.elfdisco.iconauto.ui

import android.app.Application
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.elfdisco.iconauto.core.CrashLog
import com.elfdisco.iconauto.core.History
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import com.elfdisco.iconauto.core.IconRenderer
import com.elfdisco.iconauto.core.Mode
import com.elfdisco.iconauto.core.Recipe
import com.elfdisco.iconauto.core.Source
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** The icon being worked on, the settings, and a live preview. One per screen. */
class EditorModel(app: Application) : AndroidViewModel(app) {
    data class State(
        val source: Source? = null,
        val mode: Mode = Mode.WEB,
        val recipes: Map<Mode, Recipe> = mapOf(Mode.WEB to Recipe.WEB, Mode.MAC to Recipe.MAC),
        val preview: Bitmap? = null,
        val loading: Boolean = false,
        val error: String? = null,
    ) {
        val recipe get() = recipes[mode] ?: mode.preset
        val isDefault get() = recipe == mode.preset
    }

    private val drawing = Mutex()
    private val prefs = app.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private val _state = MutableStateFlow(restore())
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        // redraw whenever the icon or a setting changes; a newer change cancels an older drawing
        viewModelScope.launch {
            state.map { it.source to it.recipe }.distinctUntilChanged().collectLatest { (src, r) ->
                if (src == null) return@collectLatest
                delay(16)
                // one drawing at a time: a cancelled one still runs to the end, so without the lock
                // dragging a slider could stack up dozens of them and run out of memory
                val bmp = runCatching { drawing.withLock { withContext(Dispatchers.Default) { IconRenderer.render(src, PREVIEW, r, IconRenderer.shape(getApplication())) } } }
                    .onFailure { if (it !is kotlinx.coroutines.CancellationException) { CrashLog.write(getApplication(), it); _state.update { s -> s.copy(error = "Couldn't draw that icon.") } } }
                    .getOrNull() ?: return@collectLatest
                _state.update { it.copy(preview = bmp) }
            }
        }
    }

    fun open(uri: Uri) {
        _state.update { it.copy(loading = true, error = null) }
        viewModelScope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { IconRenderer.load(getApplication(), uri) } }
            result.onSuccess { s -> _state.update { it.copy(source = s, preview = null, loading = false) } }
                .onFailure { e ->
                    val msg = if (e is IllegalArgumentException) e.message else "Couldn't open that image. Try choosing it with the button instead."
                    _state.update { it.copy(loading = false, error = msg) }
                }
        }
    }

    /** Start from a picture that's already in memory (an app's icon). */
    fun use(bitmap: Bitmap, name: String) {
        _state.update { it.copy(source = Source(bitmap, name.replace(Regex("[^A-Za-z0-9._-]+"), "-").trim('-').ifEmpty { "icon" }), preview = null, loading = false, error = null) }
    }

    fun setMode(m: Mode) { _state.update { it.copy(mode = m) }; save() }
    fun edit(f: (Recipe) -> Recipe) { _state.update { it.copy(recipes = it.recipes + (it.mode to f(it.recipe))) }; save() }
    fun reset() = edit { _state.value.mode.preset }
    fun clearError() = _state.update { it.copy(error = null) }

    /** The full-size result, for saving, sharing or handing back. Each one goes into [History]. */
    suspend fun final(side: Int = 1024): Bitmap? {
        val s = _state.value
        val src = s.source ?: return null
        val bmp = runCatching { drawing.withLock { withContext(Dispatchers.Default) { IconRenderer.render(src, side, s.recipe, IconRenderer.shape(getApplication())) } } }
            .onFailure { CrashLog.write(getApplication(), it); _state.update { st -> st.copy(error = "Couldn't make the icon.") } }.getOrNull() ?: return null
        withContext(Dispatchers.IO) { runCatching { History.add(getApplication(), src, s.mode, s.recipe, bmp) } }
        return bmp
    }

    /** Reopen an icon made earlier, from its original picture with the settings it had. */
    fun reopen(e: History.Entry) {
        viewModelScope.launch {
            val bmp = withContext(Dispatchers.IO) { e.source() } ?: return@launch
            _state.update { it.copy(source = Source(bmp, e.name), mode = e.mode, recipes = it.recipes + (e.mode to e.recipe),
                preview = null, loading = false, error = null) }
            save()
        }
    }

    fun fileName(): String {
        val s = _state.value
        return "${s.source?.name ?: "icon"}-iconauto-1024${if (s.mode == Mode.MAC) "-mac" else ""}.png"
    }

    // settings survive a restart, one set per mode. "recipe2.": the defaults changed on 24 Dec 2026
    // (bigger Android icon, zoom, no direction), so older saved settings are left behind.
    private fun save() {
        val s = _state.value
        prefs.edit().apply {
            putString("mode", s.mode.name)
            for ((m, r) in s.recipes) putString("recipe2.${m.name}", r.values().joinToString(","))
        }.apply()
    }

    private fun restore(): State {
        val mode = runCatching { Mode.valueOf(prefs.getString("mode", "WEB")!!) }.getOrDefault(Mode.WEB)
        val recipes = Mode.entries.associateWith { m ->
            prefs.getString("recipe2.${m.name}", null)?.split(",")?.mapNotNull { it.toFloatOrNull() }?.takeIf { it.size >= 9 }?.let(Recipe::of)
                ?: m.preset
        }
        return State(mode = mode, recipes = recipes)
    }

    companion object { const val PREVIEW = 512 }
}
