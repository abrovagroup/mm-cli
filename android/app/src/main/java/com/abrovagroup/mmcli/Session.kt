package com.abrovagroup.mmcli

import android.util.Base64
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.termux.terminal.TerminalSession
import com.termux.terminal.TerminalSessionClient
import com.termux.view.TerminalView

/** Tečka nebo značka u relace. */
enum class Indicator { OFFLINE, CONNECTING, IDLE, RUNNING, CLAUDE_WORKING, CLAUDE_WAITING, CLAUDE_IDLE }

/** Co se v relaci stalo a může stát za bublinu. */
sealed class SessionEvent {
    data class ClaudeNeedsInput(val message: String) : SessionEvent()
    data class ClaudeDone(val message: String) : SessionEvent()
    data class ClaudeFailed(val message: String) : SessionEvent()
    data class CommandFinished(val command: String, val code: Int, val seconds: Long) : SessionEvent()
}

/**
 * Jedna relace: terminál, jeho spojení s Macem a co o něm víme (složka, běžící příkaz, stav Clauda).
 *
 * Složku a příkaz hlásí shell na Macu sekvencemi OSC 7722 (integrace v MM CLI Serveru), stav Clauda
 * hlásí sám Claude Code sekvencemi OSC 7501 (pracuje, čeká na odpověď, hotovo). Obojí se čte
 * z výstupu dřív, než ho dostane emulátor (ten tyhle kódy nezná a přeskočí je).
 */
class MMSession(val record: SessionRecord, config: MacConfig, private val host: Host) :
    TerminalSessionClient, Connection.Listener {

    interface Host {
        fun sessionChanged(session: MMSession)
        fun sessionEvent(session: MMSession, event: SessionEvent)
        fun sessionEnded(session: MMSession, code: Int)
        fun sessionRecordChanged(session: MMSession)
        fun sessionConnected(session: MMSession)
        fun copyToClipboard(text: String)
        fun clipboardText(): String?
        fun bell(session: MMSession)
        fun desktopSnapshot(session: MMSession, rows: List<Pair<String, String>>)
        fun desktopError(session: MMSession, reason: String)
    }

    val connection = Connection(config, record.serverID, this)
    val terminal = TerminalSession(5000, this, object : TerminalSession.Remote {
        override fun send(data: ByteArray, offset: Int, count: Int) = connection.send(data, offset, count)
        override fun resize(columns: Int, rows: Int) = connection.resize(columns, rows)
    })

    /** Terminál na obrazovce (stránka přehledu relací), když je vidět. */
    var view: TerminalView? = null

    var state by mutableStateOf<Connection.State>(Connection.State.Idle)
        private set
    var runningCommand by mutableStateOf<String?>(null)
        private set
    /** Stav z OSC 7501: working, blocked, done, idle, error. */
    var claudeState by mutableStateOf<String?>(null)
        private set
    var claudeMessage: String? = null
        private set
    var terminalTitle by mutableStateOf<String?>(null)
        private set
    var attention by mutableStateOf(false)
        private set
    var cwd by mutableStateOf(record.cwd)
        private set
    var name by mutableStateOf(record.name)
        private set
    var toneID by mutableStateOf(record.tone)
        private set
    var prefersReading by mutableStateOf(record.prefersReading)
        private set
    /** Roste s každým výstupem, ať se čtení překreslí. */
    var revision by mutableIntStateOf(0)
        private set

    var isVisible = false
        set(value) {
            field = value
            if (value && attention) attention = false
        }

    /** Panel iTerm2 na Macu: název z iTerm2 a poslední text jeho obrazovky. */
    val isDesktop get() = connection.isDesktop
    var desktopName by mutableStateOf(record.lastTitle)
        private set
    private var lastDesktopScreen: String? = null
    private var desktopAgent by mutableStateOf<String?>(null)
    /** Claude v panelu iTerm2 pracuje (točící se značka v názvu panelu). */
    var desktopWorking by mutableStateOf(false)
        private set
    /** Claude v panelu iTerm2 čeká na volbu (podle obrazovky). */
    var desktopWaiting by mutableStateOf(false)
        private set

    private var commandStart = 0L
    private var shellReady = false
    private var startupInput: String? = null
    private val scanner = OscScanner(::handleOsc)

    init {
        // Emulátor hned, aby výstup neztratil ani terminál, který zrovna není na obrazovce.
        terminal.initializeEmulator(80, 25, 10, 20)
    }

    val tone get() = Tone.withId(toneID)

    // MARK: Popis

    val displayTitle: String
        get() {
            name?.takeIf { it.isNotBlank() }?.let { return it }
            val busy = runningCommand != null || claudeState != null
            if (busy) terminalTitle?.takeIf { it.isNotBlank() }?.let { return it }
            runningCommand?.let { return commandName(it) }
            if (isDesktop) desktopName?.let(::cleanTitle)?.takeIf { it.isNotBlank() }?.let { return it }
            cwd?.let { return folderName(it) }
            return record.lastTitle ?: "Terminál"
        }

    val isClaude get() = claudeState != null || runningCommand?.let { commandName(it) == "claude" } == true

    val isBusy get() = runningCommand != null || claudeState == "working" || claudeState == "blocked"

    val readingAgent: String?
        get() = when {
            isDesktop -> desktopAgent
            isClaude -> "Claude Code"
            runningCommand?.let { commandName(it) } == "codex" -> "Codex"
            else -> null
        }

    val hasReadingMode get() = isDesktop || readingAgent != null
    val readsScreen get() = hasReadingMode && (prefersReading ?: (readingAgent != null))

    val indicator: Indicator
        get() {
            if (isDesktop && !isVisible) return if (desktopWorking) Indicator.CLAUDE_WORKING else Indicator.IDLE
            when (state) {
                is Connection.State.Connected -> Unit
                is Connection.State.Connecting, Connection.State.Idle -> return Indicator.CONNECTING
                else -> return Indicator.OFFLINE
            }
            if (isDesktop) return when {
                desktopWaiting -> Indicator.CLAUDE_WAITING
                desktopWorking -> Indicator.CLAUDE_WORKING
                desktopAgent != null -> Indicator.CLAUDE_IDLE
                else -> Indicator.IDLE
            }
            return when (claudeState) {
                "working" -> Indicator.CLAUDE_WORKING
                "blocked" -> Indicator.CLAUDE_WAITING
                null -> if (isClaude) Indicator.CLAUDE_IDLE else if (runningCommand == null) Indicator.IDLE else Indicator.RUNNING
                else -> Indicator.CLAUDE_IDLE
            }
        }

    val statusLine: String
        get() = when (val s = state) {
            Connection.State.Idle, Connection.State.Connecting -> "Připojuji k ${connection.config.name}…"
            is Connection.State.Connected -> "${connection.config.name} · ${Connection.route(s.host)}"
            is Connection.State.Waiting -> s.reason
            is Connection.State.Paused -> s.reason
        }

    // MARK: Ovládání

    /** Panel iTerm2 se připojuje, jen když je vidět (zrcadlení stojí Mac práci). */
    fun resume() {
        if (!isDesktop || isVisible) connection.resume()
    }
    fun suspend() = connection.suspend()

    /** Napíše text do terminálu, jako by ho uživatel psal. */
    fun type(text: String) = connection.send(text)

    /** Spustí příkaz v shellu. */
    fun run(command: String) = connection.send("$command\r")

    /** Vloží text jako schránku (zachová nové řádky), případně i odešle Enter. */
    fun paste(text: String, submit: Boolean) {
        terminal.emulator?.paste(text)
        if (submit) android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ connection.send("\r") }, 80)
    }

    /** Příkaz pro novou relaci: pošle se, až shell ohlásí složku (u shellu bez integrace chvíli po připojení). */
    fun runWhenReady(text: String) {
        startupInput = text
        if (shellReady) flushStartupInput()
    }

    private fun flushStartupInput() {
        val text = startupInput ?: return
        startupInput = null
        connection.send(text)
    }

    fun rename(value: String?) {
        val trimmed = value?.trim()?.ifEmpty { null }
        name = trimmed
        record.name = trimmed
        host.sessionRecordChanged(this)
    }

    fun setTone(tone: Tone) {
        if (toneID == tone.id) return
        toneID = tone.id
        record.tone = tone.id
        host.sessionRecordChanged(this)
        host.sessionChanged(this)
    }

    fun setReading(value: Boolean) {
        prefersReading = value
        record.prefersReading = value
        host.sessionRecordChanged(this)
    }

    fun markAttention() {
        if (!isVisible && !attention) attention = true
    }

    fun updateDesktopName(name: String) {
        if (desktopName != name) {
            desktopName = name
            record.lastTitle = name
        }
        // Claude Code dává před název panelu ✳ (hotovo) nebo točící se značku (pracuje).
        val mark = name.trimStart().firstOrNull()
        desktopWorking = mark != null && (mark in WORKING_MARKS || mark in '\u2800'..'\u28FF')
        if (mark == '✳' || desktopWorking) desktopAgent = desktopAgent ?: "Claude Code"
    }

    /** Text obrazovky panelu iTerm2: místo terminálu se zobrazí celý znovu. */
    fun showDesktopScreen(screen: String) {
        if (screen == lastDesktopScreen) return
        lastDesktopScreen = screen
        desktopAgent = AgentScreen.identify(desktopName, screen)
        desktopWaiting = desktopAgent != null && AgentScreen.isAskingChoice(screen)
        // Prázdné buňky vpravo na širokém Macu pryč, ať se řádky zalomí podle telefonu.
        val text = screen.split('\n').joinToString("\r\n") { line ->
            line.filter { !it.isISOControl() }.trimEnd()
        }.trim('\r', '\n')
        val bytes = ("\u001b[3J\u001b[H\u001b[2J" + text).toByteArray()
        terminal.feed(bytes, bytes.size)
        revision++
    }

    /** Text pro čtení: posledních pár set řádků, zalomené řádky spojené. */
    fun readingText(): String {
        if (isDesktop) return lastDesktopScreen ?: ""
        val emulator = terminal.emulator ?: return ""
        val text = runCatching { emulator.screen.transcriptTextWithFullLinesJoined }.getOrDefault("")
        val lines = text.split('\n')
        return lines.takeLast(400).joinToString("\n")
    }

    /** Relace se zavírá. Vrací false, když shell na Macu ukončit nešlo. */
    fun close(killRemote: Boolean = true): Boolean = connection.close(killRemote)

    // MARK: Hlášení shellu a Clauda

    private fun handleOsc(code: Int, payload: String, belTerminated: Boolean) {
        when (code) {
            7722 -> handleShellReport(payload)
            7501 -> handleProgramStatus(payload, belTerminated)
        }
    }

    private fun handleShellReport(payload: String) {
        val kind = payload.substringBefore(';', "")
        val value = payload.substringAfter(';', "")
        when (kind) {
            "cwd" -> {
                shellReady = true
                flushStartupInput()
                if (record.cwd == value) return
                record.cwd = value
                cwd = value
                host.sessionRecordChanged(this)
            }
            "cmd" -> {
                runningCommand = clean(value)
                commandStart = System.currentTimeMillis()
                terminalTitle = null
            }
            "done" -> {
                val code = value.toIntOrNull() ?: 0
                val command = runningCommand
                if (command != null && commandStart > 0) {
                    val seconds = (System.currentTimeMillis() - commandStart) / 1000
                    if (commandName(command) != "claude" && seconds >= 20) {
                        host.sessionEvent(this, SessionEvent.CommandFinished(command, code, seconds))
                    }
                }
                runningCommand = null
                commandStart = 0
                claudeState = null
                claudeMessage = null
                terminalTitle = null
            }
            else -> return
        }
        host.sessionChanged(this)
    }

    /** OSC 7501: `state=working:msg=<base64>:title=<base64>`, dotaz `?` dostane stejnou odpověď. */
    private fun handleProgramStatus(payload: String, belTerminated: Boolean) {
        if (payload == "?") {
            connection.send("\u001b]7501;?" + if (belTerminated) "\u0007" else "\u001b\\")
            return
        }
        val fields = mutableMapOf<String, String>()
        for (pair in payload.split(':')) {
            val key = pair.substringBefore('=', "").trim()
            if (key.isEmpty()) continue
            fields[key] = pair.substringAfter('=').trim()
        }
        if (fields["id"].orEmpty().isNotEmpty()) return // jen hlavní záznam
        val new = fields["state"] ?: return
        val old = claudeState
        if (new == "clear") {
            claudeState = null
            host.sessionChanged(this)
            return
        }
        claudeState = new
        val message = (fields["msg"] ?: fields["title"])?.let(::decode)?.let(::clean)
        claudeMessage = message
        fields["title"]?.let(::decode)?.let(::cleanTitle)?.takeIf { it.isNotEmpty() && name == null }?.let { terminalTitle = it }
        if (new != old) {
            when (new) {
                "blocked" -> {
                    markAttention()
                    host.sessionEvent(this, SessionEvent.ClaudeNeedsInput(message.orEmpty()))
                }
                "done" -> if (old == "working" || old == "blocked") {
                    markAttention()
                    host.sessionEvent(this, SessionEvent.ClaudeDone(message.orEmpty()))
                }
                "error" -> {
                    markAttention()
                    host.sessionEvent(this, SessionEvent.ClaudeFailed(message.orEmpty()))
                }
            }
        }
        host.sessionChanged(this)
    }

    private fun decode(value: String): String? =
        runCatching { String(Base64.decode(value, Base64.DEFAULT), Charsets.UTF_8) }.getOrNull()

    // MARK: Connection.Listener

    override fun onState(state: Connection.State) {
        this.state = state
        host.sessionChanged(this)
    }

    override fun onOutput(data: ByteArray) {
        scanner.scan(data)
        terminal.feed(data, data.size)
        revision++
    }

    override fun onReset() {
        // Úplný reset, smazat i historii; obsah pak přijde znovu ze serveru.
        val reset = "\u001bc\u001b[3J\u001b[H\u001b[2J".toByteArray()
        terminal.feed(reset, reset.size)
        revision++
    }

    override fun onNotice(text: String) {
        val notice = "\r\n\u001b[2m[$text]\u001b[0m\r\n".toByteArray()
        terminal.feed(notice, notice.size)
    }

    override fun onSessionEnded(code: Int) {
        shellReady = false
        runningCommand = null
        claudeState = null
        terminalTitle = null
        host.sessionEnded(this, code)
    }

    override fun onSessionID(id: String) {
        record.serverID = id
        host.sessionRecordChanged(this)
    }

    override fun onDesktopSnapshot(rows: List<Pair<String, String>>, screen: String?) {
        if (screen != null && isDesktop) showDesktopScreen(screen)
        host.desktopSnapshot(this, rows)
    }

    override fun onDesktopError(reason: String) = host.desktopError(this, reason)

    override fun onConnected() {
        host.sessionConnected(this)
        if (startupInput != null) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ flushStartupInput() }, 2500)
        }
    }

    // MARK: TerminalSessionClient

    override fun onTextChanged(changedSession: TerminalSession) {
        view?.onScreenUpdated()
    }

    override fun onTitleChanged(changedSession: TerminalSession) {
        val title = changedSession.title?.let(::cleanTitle)?.ifEmpty { null }
        if (title != terminalTitle) {
            terminalTitle = title
            host.sessionChanged(this)
        }
    }

    override fun onSessionFinished(finishedSession: TerminalSession) = Unit
    override fun onCopyTextToClipboard(session: TerminalSession, text: String?) {
        text?.let(host::copyToClipboard)
    }

    override fun onPasteTextFromClipboard(session: TerminalSession?) {
        host.clipboardText()?.let { terminal.emulator?.paste(it) }
    }

    override fun onBell(session: TerminalSession) = host.bell(this)
    override fun onColorsChanged(session: TerminalSession) {
        view?.invalidate()
    }

    override fun onTerminalCursorStateChange(state: Boolean) {
        view?.setTerminalCursorBlinkerState(state, true)
    }

    override fun getTerminalCursorStyle(): Int? = null
    override fun logError(tag: String?, message: String?) { Log.e(tag ?: "MMCLI", message ?: "") }
    override fun logWarn(tag: String?, message: String?) { Log.w(tag ?: "MMCLI", message ?: "") }
    override fun logInfo(tag: String?, message: String?) = Unit
    override fun logDebug(tag: String?, message: String?) = Unit
    override fun logVerbose(tag: String?, message: String?) = Unit
    override fun logStackTraceWithMessage(tag: String?, message: String?, e: Exception?) { Log.e(tag ?: "MMCLI", message, e) }
    override fun logStackTrace(tag: String?, e: Exception?) { Log.e(tag ?: "MMCLI", "", e) }

    companion object {
        private const val WORKING_MARKS = "◐◑◒◓◴◵◶◷✢✶✻✽·"

        fun commandName(command: String): String {
            val words = command.split(' ').filter { it.isNotEmpty() }
            val skip = setOf("sudo", "exec", "time", "nohup", "env")
            val name = words.firstOrNull { !it.contains('=') && it !in skip } ?: words.firstOrNull() ?: command
            return name.substringAfterLast('/')
        }

        fun folderName(path: String): String {
            if (path == "/") return "/"
            val parts = path.split('/').filter { it.isNotEmpty() }
            if (path.startsWith("/Users/") && parts.size == 2) return "~"
            return parts.lastOrNull() ?: path
        }

        /** Cesta pro zobrazení: domovská složka jako ~. */
        fun displayPath(path: String): String {
            val parts = path.split('/').filter { it.isNotEmpty() }
            if (path.startsWith("/Users/") && parts.size >= 2) {
                val rest = parts.drop(2).joinToString("/")
                return if (rest.isEmpty()) "~" else "~/$rest"
            }
            return path
        }

        /** Text od programu: bez řídicích a neviditelných znaků, nanejvýš 300 znaků. */
        fun clean(text: String): String {
            val filtered = text.filter { ch ->
                when (Character.getType(ch).toByte()) {
                    Character.CONTROL, Character.FORMAT, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> false
                    else -> true
                }
            }.trim()
            return if (filtered.length > 300) filtered.take(300) + "…" else filtered
        }

        /** Titulek od programu (Claude dává před něj ✳ nebo točící se znak): jen text. */
        fun cleanTitle(title: String): String {
            val text = clean(title)
            val start = text.indexOfFirst { it.isLetterOrDigit() }
            return if (start < 0) "" else text.substring(start)
        }
    }
}

/**
 * Najde ve výstupu sekvence OSC 7722 a 7501 (i rozdělené mezi dva kusy výstupu). Výstup nemění.
 */
class OscScanner(private val handler: (code: Int, payload: String, belTerminated: Boolean) -> Unit) {
    private var state = 0
    private val buffer = java.io.ByteArrayOutputStream()

    fun scan(data: ByteArray) {
        for (byte in data) {
            val b = byte.toInt() and 0xFF
            when (state) {
                0 -> if (b == 0x1B) state = 1
                1 -> if (b == ']'.code) { state = 2; buffer.reset() } else state = if (b == 0x1B) 1 else 0
                2 -> when (b) {
                    0x07 -> { finish(true); state = 0 }
                    0x1B -> state = 3
                    else -> if (buffer.size() < 4096) buffer.write(b) else state = 0
                }
                3 -> {
                    if (b == '\\'.code) finish(false)
                    state = if (b == 0x1B) 1 else 0
                }
            }
        }
    }

    private fun finish(bel: Boolean) {
        val text = buffer.toString(Charsets.UTF_8.name())
        val code = text.substringBefore(';', "").toIntOrNull() ?: return
        if (code != 7722 && code != 7501) return
        handler(code, text.substringAfter(';'), bel)
    }
}
