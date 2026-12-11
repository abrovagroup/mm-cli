package com.abrovagroup.mmcli

import android.os.Handler
import android.os.Looper
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.X509TrustManager

/**
 * Spojení jedné relace s MM CLI Serverem na Macu (stejný protokol jako aplikace pro iPhone).
 *
 * Zkouší všechny známé adresy Macu najednou (místní síť, jméno `.local`, Tailscale) a použije první,
 * která odpoví. Certifikát serveru musí mít přesně otisk z nastavení, klíč jde v první zprávě
 * (`attach`). Relace na Macu běží dál i bez telefonu; po návratu se dopošle jen výstup, který
 * aplikace ještě nemá (`offset`).
 *
 * Stav se mění jen na hlavním vlákně.
 */
class Connection(config: MacConfig, sessionID: String, private val listener: Listener) {
    sealed class State {
        data object Idle : State()
        data object Connecting : State()
        data class Connected(val host: String) : State()
        /** Bez spojení, samo to zkouší znovu. */
        data class Waiting(val reason: String) : State()
        /** Bez spojení, znovu až na pokyn (terminál převzalo jiné připojení, Mac odmítl klíč). */
        data class Paused(val reason: String) : State()
    }

    interface Listener {
        fun onState(state: State)
        fun onOutput(data: ByteArray)
        /** Terminál se má vyčistit, server pošle celý obsah znovu. */
        fun onReset()
        fun onNotice(text: String)
        /** Shell na Macu skončil (`exit`). */
        fun onSessionEnded(code: Int)
        fun onSessionID(id: String)
        fun onConnected()
        /** Seznam panelů iTerm2 na Macu (id, název) a u zrcadlené relace text její obrazovky. */
        fun onDesktopSnapshot(rows: List<Pair<String, String>>, screen: String?)
        fun onDesktopError(reason: String)
    }

    var config = config
        private set
    var state: State = State.Idle
        private set(value) {
            if (field == value) return
            field = value
            listener.onState(value)
        }
    var sessionID = sessionID
        private set
    val isAttached get() = attached
    /** Relace je panel iTerm2 na Macu (zrcadlení), ne vlastní shell. */
    val isDesktop get() = sessionID.startsWith("iterm:")

    /** Ptát se Macu na panely iTerm2 (jen vybraná relace, dokud je aplikace na obrazovce). */
    var watchesDesktop = false
        set(value) {
            if (field == value) return
            field = value
            main.removeCallbacks(desktopPoll)
            if (value) requestDesktop()
        }
    private var desktopPending = false
    private val desktopPoll = Runnable { requestDesktop() }

    private val main = Handler(Looper.getMainLooper())
    private var attempts = mutableListOf<Pair<WebSocket, String>>()
    private var socket: WebSocket? = null
    private var socketHost = ""
    private var attached = false
    private var active = false
    private var closed = false
    private var retryDelay = 300L
    private val retry = Runnable { connect() }
    private val attemptTimeout = Runnable { attemptsTimedOut() }
    private var lastError: Pair<String, Int>? = null
    private var offset = 0L
    private var hasContent = false
    private var restartRequested = false
    private var expectingNewSession = false
    private var pendingInput = ByteArray(0)
    private var cols = 80
    private var rows = 25

    private val client: OkHttpClient get() = clientFor(config.pin)

    // MARK: Ovládání

    /** Aplikace je na obrazovce: připojit a držet spojení. */
    fun resume() {
        if (closed) return
        active = true
        retryDelay = 300
        if (socket != null || attempts.isNotEmpty()) return
        if (state !is State.Waiting) state = State.Connecting
        connect()
    }

    /** Aplikace jde na pozadí: spojení zavřít, relace na Macu běží dál. */
    fun suspend() {
        active = false
        teardown()
        state = State.Idle
    }

    fun reconnectNow() {
        if (closed) return
        teardown()
        active = true
        retryDelay = 300
        state = State.Connecting
        connect()
    }

    /** Síť se změnila: bez spojení zkusit hned znovu. */
    fun networkAvailable() {
        if (!active || closed) return
        if (socket == null && attempts.isEmpty()) {
            main.removeCallbacks(retry)
            retryDelay = 300
            connect()
        }
    }

    /** Ukončí shell na Macu a otevře nový v čistém terminálu. */
    fun restartSession() {
        restartRequested = true
        if (attached) {
            sendJSON(JSONObject().put("type", "kill"))
        } else {
            startNewSession()
            listener.onReset()
            restartRequested = false
        }
    }

    /** Po konci shellu: navázat novou relací ve stejné kartě. */
    fun continueWithNewSession() {
        if (closed) return
        startNewSession()
        expectingNewSession = true
        if (socket != null) sendAttach() else resume()
    }

    /**
     * Relace se zavírá: ukončit shell na Macu a spojení. Vrací false, když shell ukončit nešlo
     * (bez spojení), pak ho má ukončit jiné připojení přes [killRemoteSessions].
     */
    fun close(killRemote: Boolean = true): Boolean {
        if (closed) return true
        closed = true
        active = false
        val delivered = attached
        val open = socket
        if (killRemote && attached && open != null) {
            open.send(JSONObject().put("type", "kill").toString())
            socket = null
            open.close(1001, null)
        }
        teardown()
        state = State.Idle
        return delivered
    }

    /** Ukončí na Macu relace zavřených karet, které se tehdy nepodařilo ukončit. */
    fun killRemoteSessions(ids: List<String>) {
        if (!attached) return
        ids.filter { it != sessionID }.forEach { sendJSON(JSONObject().put("type", "killSession").put("session", it)) }
    }

    fun send(data: ByteArray, offset: Int = 0, count: Int = data.size) {
        val open = socket
        if (open == null || !attached) {
            if (!isDesktop && pendingInput.size + count <= 16 * 1024) pendingInput += data.copyOfRange(offset, offset + count)
            return
        }
        open.send(data.toByteString(offset, count))
    }

    fun send(text: String) = send(text.toByteArray())

    fun resize(cols: Int, rows: Int) {
        if (cols <= 0 || rows <= 0 || (cols == this.cols && rows == this.rows)) return
        this.cols = cols
        this.rows = rows
        if (attached) sendJSON(JSONObject().put("type", "resize").put("cols", cols).put("rows", rows))
    }

    // MARK: Navázání spojení

    private fun connect() {
        if (!active || closed || socket != null || attempts.isNotEmpty()) return
        main.removeCallbacks(retry)
        lastError = null
        for (host in config.hosts) {
            val urlHost = if (host.contains(":")) "[$host]" else host
            val request = runCatching { Request.Builder().url("https://$urlHost:${config.port}/").build() }.getOrNull() ?: continue
            attempts += client.newWebSocket(request, Attempt(host)) to host
        }
        if (attempts.isEmpty()) {
            state = State.Waiting("Chybí adresa Macu")
            return
        }
        main.postDelayed(attemptTimeout, 6000)
    }

    private fun attemptsTimedOut() {
        if (socket != null || attempts.isEmpty()) return
        val pending = attempts
        attempts = mutableListOf()
        pending.forEach { it.first.cancel() }
        note("Mac neodpovídá", 1)
        attemptsFailed()
    }

    private fun attemptsFailed() {
        main.removeCallbacks(attemptTimeout)
        state = State.Waiting(lastError?.first ?: "Mac je nedostupný")
        scheduleRetry()
    }

    private fun scheduleRetry() {
        if (!active || closed) return
        main.removeCallbacks(retry)
        main.postDelayed(retry, retryDelay)
        retryDelay = (retryDelay * 2).coerceAtMost(5000)
    }

    private fun teardown() {
        main.removeCallbacks(desktopPoll)
        desktopPending = false
        main.removeCallbacks(retry)
        main.removeCallbacks(attemptTimeout)
        val pending = attempts
        attempts = mutableListOf()
        pending.forEach { it.first.cancel() }
        socket?.let {
            socket = null
            it.close(1001, null)
        }
        attached = false
    }

    private fun socketLost(reason: String?) {
        val lost = socket ?: return
        socket = null
        attached = false
        lost.cancel()
        state = State.Waiting(reason ?: "Spojení přerušeno")
        retryDelay = 300
        scheduleRetry()
    }

    private fun note(text: String, rank: Int) {
        val current = lastError
        if (current == null || rank > current.second) lastError = text to rank
    }

    private fun describe(error: Throwable): Pair<String, Int> = when {
        error is SSLHandshakeException -> "Certifikát Macu nesouhlasí" to 4
        error is java.net.SocketTimeoutException -> "Mac neodpovídá" to 1
        error is java.net.UnknownHostException -> "Mac je nedostupný" to 1
        else -> "Mac je nedostupný" to 1
    }

    /** Jeden pokus o spojení na jednu adresu. Vyhrává první, který se otevře. */
    private inner class Attempt(private val host: String) : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) = main.post {
            val index = attempts.indexOfFirst { it.first === webSocket }
            if (index < 0 || socket != null) {
                webSocket.cancel()
                return@post
            }
            attempts.removeAt(index)
            val losers = attempts
            attempts = mutableListOf()
            losers.forEach { it.first.cancel() }
            main.removeCallbacks(attemptTimeout)
            socket = webSocket
            socketHost = host
            attached = false
            retryDelay = 300
            sendAttach()
        }.let {}

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            val data = bytes.toByteArray()
            main.post { if (webSocket === socket) handleOutput(data) }
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            main.post { if (webSocket === socket) handleControl(text) }
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            val described = describe(t)
            main.post {
                val index = attempts.indexOfFirst { it.first === webSocket }
                if (index >= 0) {
                    attempts.removeAt(index)
                    note(described.first, described.second)
                    if (attempts.isEmpty() && socket == null) attemptsFailed()
                } else if (webSocket === socket) {
                    socketLost(described.first)
                }
            }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            main.post { if (webSocket === socket) socketLost(null) }
        }
    }

    // MARK: Zprávy

    private fun handleOutput(data: ByteArray) {
        offset += data.size
        if (data.isNotEmpty()) hasContent = true
        listener.onOutput(data)
    }

    private fun handleControl(text: String) {
        val json = runCatching { JSONObject(text) }.getOrNull() ?: return
        when (json.optString("type")) {
            "attached" -> {
                val mode = json.optString("mode", "new")
                val base = json.optLong("offset", 0)
                when (mode) {
                    "replay" -> listener.onReset()
                    "new" -> if (restartRequested) listener.onReset()
                        else if (hasContent && !expectingNewSession) listener.onNotice("nová relace")
                }
                restartRequested = false
                expectingNewSession = false
                offset = base
                attached = true
                state = State.Connected(socketHost)
                listener.onConnected()
                desktopPending = false
                requestDesktop()
                flushPendingInput()
            }
            "desktopSnapshot" -> {
                if (watchesDesktop) {
                    val list = json.optJSONArray("sessions")
                    val rows = if (list == null) emptyList() else List(list.length()) { index ->
                        val row = list.getJSONObject(index)
                        row.optString("id") to row.optString("name")
                    }
                    val screen = if (json.has("screen") && !json.isNull("screen")) json.optString("screen") else null
                    listener.onDesktopSnapshot(rows, screen)
                }
                scheduleDesktopPoll(if (isDesktop) 600 else 2000)
            }
            "desktopError" -> {
                if (watchesDesktop) listener.onDesktopError(json.optString("reason", "Relace Macu nejsou dostupné."))
                if (json.optString("operation") == "sync") scheduleDesktopPoll(5000)
            }
            "exit" -> {
                attached = false
                if (restartRequested) {
                    startNewSession()
                    expectingNewSession = true
                    sendAttach()
                } else {
                    listener.onSessionEnded(json.optInt("code", 0))
                }
            }
            "detached" -> {
                val taken = socket ?: return
                socket = null
                attached = false
                taken.cancel()
                state = State.Paused("Terminál převzalo jiné připojení")
            }
            "denied" -> {
                val refused = socket ?: return
                socket = null
                attached = false
                refused.cancel()
                state = State.Paused("Mac odmítl klíč aplikace")
            }
        }
    }

    private fun startNewSession() {
        sessionID = UUID.randomUUID().toString().lowercase()
        offset = 0
        attached = false
        listener.onSessionID(sessionID)
    }

    private fun requestDesktop() {
        if (!attached || !watchesDesktop || desktopPending) return
        desktopPending = true
        sendJSON(JSONObject().put("type", "desktopSync"))
    }

    private fun scheduleDesktopPoll(delay: Long) {
        desktopPending = false
        if (!attached || !watchesDesktop) return
        main.removeCallbacks(desktopPoll)
        main.postDelayed(desktopPoll, delay)
    }

    private fun sendAttach() {
        sendJSON(
            JSONObject()
                .put("type", if (isDesktop) "desktopAttach" else "attach")
                .put("token", config.token)
                .put("session", sessionID)
                .put("offset", offset)
                .put("cols", cols)
                .put("rows", rows),
        )
    }

    private fun flushPendingInput() {
        if (pendingInput.isEmpty()) return
        val data = pendingInput
        pendingInput = ByteArray(0)
        send(data)
    }

    private fun sendJSON(json: JSONObject) {
        socket?.send(json.toString())
    }

    companion object {
        private val clients = mutableMapOf<String, OkHttpClient>()

        /** Jeden klient (vlákna, spojení) pro všechny relace se stejným Macem. */
        @Synchronized
        private fun clientFor(pin: String): OkHttpClient = clients.getOrPut(pin) {
            val trust = object : X509TrustManager {
                override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) =
                    throw CertificateException("Klientský certifikát se nepoužívá")

                override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                    val leaf = chain?.firstOrNull() ?: throw CertificateException("Chybí certifikát")
                    val digest = MessageDigest.getInstance("SHA-256").digest(leaf.encoded)
                    if (digest.joinToString("") { "%02x".format(it) } != pin) {
                        throw CertificateException("Certifikát Macu nesouhlasí")
                    }
                }

                override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
            }
            val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
            OkHttpClient.Builder()
                .sslSocketFactory(context.socketFactory, trust)
                // Certifikát je ověřený otiskem, jméno v něm se nekontroluje (Mac má víc adres).
                .hostnameVerifier { _, _ -> true }
                .connectTimeout(6, TimeUnit.SECONDS)
                .readTimeout(0, TimeUnit.SECONDS)
                .pingInterval(10, TimeUnit.SECONDS)
                .build()
        }

        fun route(host: String) =
            if (host.startsWith("100.") || host.endsWith(".ts.net") || host.startsWith("fd7a:")) "Tailscale" else "místní síť"
    }
}
