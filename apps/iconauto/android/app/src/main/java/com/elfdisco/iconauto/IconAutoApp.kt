package com.elfdisco.iconauto

import android.app.Application
import com.elfdisco.iconauto.core.CrashLog

class IconAutoApp : Application() {
    override fun onCreate() {
        super.onCreate()
        CrashLog.install(this)
    }
}
