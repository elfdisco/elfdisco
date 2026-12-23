package com.elfdisco.links.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/** Everything the app knows about the server. Short-link hostnames always come from the server. */
object Config {
    const val SUPABASE_URL = "https://lypbillwjaeghfpjrgnt.supabase.co"
    const val SUPABASE_KEY = "sb_publishable_E8x3dkAa6ewCg78hkrYT0w_S8K7mvb1" // publishable: safe to ship
    const val DASHBOARD_URL = "https://elfdisco.com/links/"
    const val FALLBACK_HOST = "elfdisco.com"
}

@Serializable
data class ShortLink(
    val id: String,
    @SerialName("domain_id") val domainId: String,
    val slug: String,
    @SerialName("slug_kind") val slugKind: String,
    val destination: String,
    val title: String? = null,
    @SerialName("is_active") val isActive: Boolean = true,
    @SerialName("click_count") val clickCount: Long = 0,
    @SerialName("created_at") val createdAt: String,
)

@Serializable
data class Plan(
    val id: String,
    val name: String,
    @SerialName("can_shorten") val canShorten: Boolean,
    @SerialName("custom_slugs") val customSlugs: Boolean,
    @SerialName("min_custom_slug_length") val minCustomSlugLength: Int,
    @SerialName("links_per_month") val linksPerMonth: Int? = null,
)

@Serializable
data class Account(
    val plan: Plan? = null,
    @SerialName("links_this_month") val linksThisMonth: Int? = null,
    val domains: List<Domain>? = null,
) {
    @Serializable
    data class Domain(val hostname: String, @SerialName("is_default") val isDefault: Boolean)

    val linksLeft: Int? get() = plan?.linksPerMonth?.let { maxOf(0, it - (linksThisMonth ?: 0)) }
    val defaultHost: String get() =
        domains?.firstOrNull { it.isDefault }?.hostname ?: domains?.firstOrNull()?.hostname ?: Config.FALLBACK_HOST
}

@Serializable
data class SlugStatus(val ok: Boolean, val slug: String? = null, val problem: String? = null, val message: String)

@Serializable
internal data class DomainRow(val id: String, val hostname: String)

/** One sentence a person can read. The server's own messages are already written that way. */
class LinksException(message: String) : Exception(message)
