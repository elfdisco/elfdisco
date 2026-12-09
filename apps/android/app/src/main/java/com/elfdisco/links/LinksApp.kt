package com.elfdisco.links

import android.app.Application
import com.elfdisco.links.data.LinksRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

class LinksApp : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    lateinit var links: LinksRepository
        private set

    override fun onCreate() {
        super.onCreate()
        links = LinksRepository(this, appScope)
    }
}
