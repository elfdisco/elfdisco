package com.elfdisco.links.data

import android.content.Context
import io.github.jan.supabase.auth.Auth
import io.github.jan.supabase.auth.auth
import io.github.jan.supabase.auth.exception.AuthRestException
import io.github.jan.supabase.auth.providers.builtin.Email
import io.github.jan.supabase.auth.status.SessionStatus
import io.github.jan.supabase.createSupabaseClient
import io.github.jan.supabase.exceptions.HttpRequestException
import io.github.jan.supabase.exceptions.RestException
import io.github.jan.supabase.postgrest.Postgrest
import io.github.jan.supabase.postgrest.postgrest
import io.github.jan.supabase.postgrest.query.Order
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.IOException

/**
 * The one place the app talks to elfdisco. The share sheet and the main screen both use it, and it
 * calls the same server functions as the website and the Mac app, so every app follows one set of rules.
 */
class LinksRepository(context: Context, private val scope: CoroutineScope) {

    sealed interface Status {
        data object Starting : Status
        data object SignedOut : Status
        data object NoAccess : Status
        data object Ready : Status
        data class Failed(val message: String) : Status
    }

    data class State(
        val status: Status = Status.Starting,
        val email: String? = null,
        val account: Account? = null,
        val recents: List<ShortLink> = emptyList(),
        val hosts: Map<String, String> = emptyMap(),
    ) {
        val canChooseName get() = account?.plan?.customSlugs == true
        val defaultHost get() = account?.defaultHost ?: Config.FALLBACK_HOST
        fun host(link: ShortLink) = hosts[link.domainId] ?: defaultHost
        fun label(link: ShortLink) = "${host(link)}/${link.slug}"
        fun url(link: ShortLink) = "https://${label(link)}"
    }

    private val client = createSupabaseClient(Config.SUPABASE_URL, Config.SUPABASE_KEY) {
        install(Auth) { sessionManager = SecureSessionStore(context) }
        install(Postgrest)
    }

    private val _state = MutableStateFlow(State())
    private var lastSeenSent = 0L
    val state: StateFlow<State> = _state.asStateFlow()

    init {
        scope.launch {
            var loaded: String? = null
            client.auth.sessionStatus.collect { s ->
                when (s) {
                    is SessionStatus.Initializing -> Unit
                    is SessionStatus.NotAuthenticated -> { loaded = null; _state.value = State(status = Status.SignedOut) }
                    is SessionStatus.Authenticated -> {
                        val user = s.session.user?.id
                        _state.update { it.copy(email = s.session.user?.email) }
                        if (user != loaded) { loaded = user; refresh() }
                    }
                    is SessionStatus.RefreshFailure -> {
                        // offline: keep the session and what's on screen; it refreshes when the network is back
                        if (_state.value.status == Status.Starting) _state.update { it.copy(status = Status.Failed(OFFLINE)) }
                    }
                }
            }
        }
    }

    /** Waits until we know whether someone's signed in, so the share sheet doesn't flash the wrong screen. */
    suspend fun settled(): State = state.first { it.status != Status.Starting }

    suspend fun signIn(email: String, password: String) = call {
        client.auth.signInWith(Email) { this.email = email.trim(); this.password = password }
    }

    fun signOut() = scope.launch { try { client.auth.signOut() } catch (e: CancellationException) { throw e } catch (_: Exception) {}; _state.value = State(status = Status.SignedOut) }

    suspend fun refresh() {
        try {
            val a = scope.async { call { client.postgrest.rpc("shortlink_account").decodeAs<Account?>() } }
            val d = scope.async { call { client.postgrest.from("short_domains").select().decodeList<DomainRow>() } }
            val r = scope.async { call { recentQuery() } }
            val account = a.await()
            val hosts = d.await().associate { it.id to it.hostname }
            val recents = r.await()
            if (System.currentTimeMillis() - lastSeenSent > 30 * 60_000L) {
                lastSeenSent = System.currentTimeMillis()
                // tells the admin page this account used the Android app; failures don't matter
                scope.launch { runCatching { client.postgrest.rpc("record_seen", buildJsonObject { put("p_app", "android") }) } }
            }
            _state.update {
                it.copy(account = account, hosts = hosts, recents = recents,
                    status = if (account?.plan?.canShorten == true) Status.Ready else Status.NoAccess)
            }
        } catch (e: CancellationException) { throw e
        } catch (e: Exception) {
            if (client.auth.currentSessionOrNull() == null) { _state.value = State(status = Status.SignedOut); return }
            if (_state.value.status != Status.Ready) _state.update { it.copy(status = Status.Failed(e.message ?: OFFLINE)) }
        }
    }

    private suspend fun recentQuery() = client.postgrest.from("short_links").select {
        order("created_at", Order.DESCENDING)
        limit(RECENT_COUNT.toLong())
    }.decodeList<ShortLink>()

    data class Made(val link: ShortLink, val reused: Boolean)

    /**
     * Make a short link. Without a chosen name, a link already made for the same address is reused,
     * so sharing the same page twice doesn't leave duplicates.
     */
    suspend fun shorten(destination: String, name: String? = null): Made {
        val st = settled()
        when (st.status) {
            Status.SignedOut -> throw LinksException("Sign in first.")
            Status.NoAccess -> throw LinksException("Short links aren't switched on for this account.")
            else -> Unit
        }
        val chosen = name?.trim()?.takeIf { it.isNotEmpty() }
        if (chosen == null) {
            st.recents.firstOrNull { it.isActive && it.slugKind == "random" && LinkText.sameAddress(it.destination, destination) }
                ?.let { return Made(it, reused = true) }
        }
        val link = call {
            client.postgrest.rpc("shortlink_create", buildJsonObject {
                put("p_destination", destination.trim())
                put("p_slug", chosen)
            }).decodeAs<ShortLink>()
        }
        _state.update {
            it.copy(
                recents = (listOf(link) + it.recents.filter { r -> r.id != link.id }).take(RECENT_COUNT),
                account = it.account?.copy(linksThisMonth = (it.account.linksThisMonth ?: 0) + 1),
            )
        }
        return Made(link, reused = false)
    }

    /** Give a link a different name (e.g. right after sharing made a random one). */
    suspend fun rename(link: ShortLink, newName: String): ShortLink {
        val updated = call {
            client.postgrest.rpc("shortlink_update", buildJsonObject {
                put("p_id", link.id)
                put("p_slug", newName.trim())
            }).decodeAs<ShortLink>()
        }
        _state.update { s -> s.copy(recents = s.recents.map { if (it.id == updated.id) updated else it }) }
        return updated
    }

    suspend fun nameStatus(name: String): SlugStatus? = try {
        call { client.postgrest.rpc("shortlink_slug_status", buildJsonObject { put("p_slug", name) }).decodeAs<SlugStatus>() }
    } catch (e: CancellationException) { throw e } catch (_: Exception) { null }

    /** Run a request and turn whatever went wrong into one readable sentence. */
    private suspend fun <T> call(block: suspend () -> T): T = try {
        block()
    } catch (e: CancellationException) { throw e
    } catch (e: AuthRestException) {
        throw LinksException(if (e.errorDescription.contains("invalid login", true)) "That email and password don't match." else e.errorDescription)
    } catch (e: RestException) {
        throw LinksException(e.error)
    } catch (e: HttpRequestException) { throw LinksException(OFFLINE)
    } catch (e: IOException) { throw LinksException(OFFLINE) }

    companion object {
        const val RECENT_COUNT = 50
        const val OFFLINE = "Can't reach elfdisco. Check your connection."
    }
}
