package com.elfdisco.links.data

import android.util.Patterns

/** Small text rules shared by every screen, matching the website and the Mac app. */
object LinkText {
    /** The first web link in shared text such as "Have a look: bbc.co.uk/news". */
    fun firstLink(text: String?): String? {
        val t = text?.trim().orEmpty()
        if (t.isEmpty() || t.length > 8000) return null
        val m = Patterns.WEB_URL.matcher(t)
        while (m.find()) {
            val s = m.group().trimEnd('.', ',', ')', ']', '!', '?', ';', ':', '"', '\'')
            val scheme = Regex("^([a-zA-Z][a-zA-Z0-9+.-]*):").find(s)?.groupValues?.get(1)?.lowercase()
            if (scheme != null && scheme != "http" && scheme != "https") continue
            if (scheme == null && !s.contains('.')) continue
            if (s.contains('@') && !s.contains('/')) continue      // an email address, not a link
            return s
        }
        return null
    }

    /** Lower case, spaces to dashes: the same tidying the website does as you type. */
    fun tidyName(s: String): String =
        s.lowercase().replace(Regex("['’]"), "").replace(Regex("[\\s_]+"), "-")

    fun sameAddress(a: String, b: String): Boolean {
        fun norm(s: String) = s.trim().let { if (Regex("^[a-zA-Z][a-zA-Z0-9+.-]*:").containsMatchIn(it)) it else "https://$it" }
        return norm(a) == norm(b)
    }

    fun pretty(destination: String): String =
        destination.replace(Regex("^https?://(www\\.)?", RegexOption.IGNORE_CASE), "").removeSuffix("/")
}
