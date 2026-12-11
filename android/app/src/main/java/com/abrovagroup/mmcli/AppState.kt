package com.abrovagroup.mmcli

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** Bublina dole: co se stalo v jiné relaci, tip, chyba. */
data class ToastData(
    val title: String,
    val body: String = "",
    val tint: androidx.compose.ui.graphics.Color = Status.online,
    val action: String? = null,
    val onTap: (() -> Unit)? = null,
    val id: Long = System.nanoTime(),
    val seconds: Long = 5,
)

enum class Sheet { OVERVIEW, SETTINGS, COMPOSER, GESTURES }

/** Stav aplikace: relace, vybraná relace, otevřené okno. Všechno na hlavním vlákně. */
class AppState(private val context: Context, val store: Store) : MMSession.Host {
    var config by mutableStateOf(store.config)
        private set
    val sessions = mutableStateListOf<MMSession>()
    var selected by mutableIntStateOf(0)
        private set
    var sheet by mutableStateOf<Sheet?>(null)
    var deadZoneEditor by mutableStateOf(false)
    var toast by mutableStateOf<ToastData?>(null)
    /** Odkaz na jiný Mac, který čeká na potvrzení. */
    var pendingSetup by mutableStateOf<MacConfig?>(null)
    /** Relace, která se má přejmenovat (dialog). */
    var renaming by mutableStateOf<MMSession?>(null)
    /** Relace, kterou zavírá potvrzovací dialog (něco v ní běží). */
    var confirmClose by mutableStateOf<MMSession?>(null)
    var confirmRestart by mutableStateOf<MMSession?>(null)
    /** Požadavek na klávesnici (zvýší se, UI ji otevře u vybraného terminálu). */
    var keyboardRequest by mutableIntStateOf(0)
        private set
    var appActive = false
        private set
    /** Ctrl a Alt z lišty kláves platí pro další stisk. */
    var ctrlArmed by mutableStateOf(false)
    var altArmed by mutableStateOf(false)
    /** Systémový vzhled, když je v nastavení „Podle systému“. */
    var systemDark by mutableStateOf(true)

    private val main = Handler(Looper.getMainLooper())

    val current: MMSession? get() = sessions.getOrNull(selected)
    val dark: Boolean get() = when (store.appearance) {
        "light" -> false
        "system" -> systemDark
        else -> true
    }

    fun palette(session: MMSession? = current) = Palette(session?.tone ?: Tone.ruby, dark)

    // MARK: Spuštění

    fun start() {
        val config = config ?: return
        val (records, selected) = store.loadSessions()
        sessions.clear()
        sessions.addAll(records.map { MMSession(it, config, this) })
        this.selected = selected
        sessions.forEach(::assignToneIfNeeded)
        updateVisibility()
    }

    /** Odkaz z instalace: první propojení hned, jiný Mac až po potvrzení. */
    fun offerSetup(new: MacConfig) {
        val old = config
        if (old == null || (old.pin == new.pin && old.token == new.token)) applySetup(new) else pendingSetup = new
    }

    fun applySetup(new: MacConfig) {
        pendingSetup = null
        val changedMac = config?.pin != new.pin || config?.token != new.token
        store.config = new
        config = new
        if (changedMac || sessions.isEmpty()) {
            sessions.forEach { it.close(killRemote = false) }
            sessions.clear()
            start()
            if (appActive) sessions.forEach { it.resume() }
        } else {
            sessions.forEach { it.connection.reconnectNow() }
        }
        if (changedMac) toast = ToastData("Propojeno s Macem", new.name, Status.online)
    }

    fun setActive(active: Boolean) {
        appActive = active
        if (active) {
            updateVisibility()
            current?.resume()
            sessions.forEach { it.resume() }
        } else {
            sessions.forEach {
                it.connection.watchesDesktop = false
                it.suspend()
            }
        }
    }

    fun networkAvailable() = sessions.forEach { it.connection.networkAvailable() }

    // MARK: Relace

    fun select(index: Int) {
        if (index !in sessions.indices || index == selected) return
        selected = index
        updateVisibility()
        save()
    }

    fun select(session: MMSession) = sessions.indexOf(session).takeIf { it >= 0 }?.let(::select)

    /** Vidět je jen vybraná relace: jen ta se ptá na panely iTerm2, zrcadlené panely mimo obrazovku se odpojí. */
    private fun updateVisibility() {
        sessions.forEachIndexed { index, session ->
            val visible = index == selected
            session.isVisible = visible
            session.connection.watchesDesktop = appActive && visible
            if (session.isDesktop && !visible && session.state != Connection.State.Idle) session.suspend()
            if (visible && appActive) session.resume()
        }
    }

    fun requestKeyboard() {
        current?.let { if (it.readsScreen) it.setReading(false) }
        keyboardRequest++
    }

    fun addSession(directory: String? = null, command: String? = null) {
        val config = config ?: return
        if (sessions.count { !it.isDesktop } >= MAX_SESSIONS) {
            toast = ToastData("Víc relací nejde", "Nejvýš $MAX_SESSIONS. Nějakou zavři v přehledu tahem doleva.", Status.pending)
            return
        }
        val record = SessionRecord(SessionRecord.newID(), cwd = directory)
        val session = MMSession(record, config, this)
        sessions += session
        assignToneIfNeeded(session)
        if (appActive) session.resume()
        val parts = listOfNotNull(directory?.let { "cd ${shellQuote(it)}" }, command)
        if (parts.isNotEmpty()) session.runWhenReady(parts.joinToString(" && ") + "\r")
        select(sessions.size - 1)
        save()
    }

    fun requestClose(session: MMSession) {
        if (session !in sessions || session.isDesktop) return
        if (session.isBusy) confirmClose = session else close(session)
    }

    fun close(session: MMSession, killRemote: Boolean = true) {
        val index = sessions.indexOf(session)
        if (index < 0) return
        val delivered = session.close(killRemote)
        if (killRemote && !delivered) store.pendingKills = store.pendingKills + session.record.serverID
        val wasCurrent = index == selected
        sessions.removeAt(index)
        if (sessions.isEmpty()) {
            val fresh = MMSession(SessionRecord(SessionRecord.newID()), config ?: return, this)
            sessions += fresh
            assignToneIfNeeded(fresh)
            if (appActive) fresh.resume()
            selected = 0
        } else {
            selected = if (wasCurrent) minOf(index, sessions.size - 1) else if (index < selected) selected - 1 else selected
        }
        updateVisibility()
        save()
    }

    fun move(from: Int, to: Int) {
        if (from !in sessions.indices || to !in sessions.indices || from == to) return
        val currentSession = current
        val item = sessions.removeAt(from)
        sessions.add(to, item)
        selected = sessions.indexOf(currentSession).coerceAtLeast(0)
        save()
    }

    fun restart(session: MMSession) = session.connection.restartSession()

    /** Nová relace dostane tón, který ještě žádná nemá (jako projekty v Mailu). */
    private fun assignToneIfNeeded(session: MMSession) {
        if (session.toneID != null) return
        val used = sessions.filter { it !== session }.mapNotNull { it.toneID }.toSet()
        val index = sessions.indexOf(session).coerceAtLeast(0)
        session.setTone(Tone.all.firstOrNull { it.id !in used } ?: Tone.all[index % Tone.all.size])
    }

    fun save() {
        if (sessions.isEmpty()) return
        store.saveSessions(sessions.map { it.record }, selected)
    }

    // MARK: MMSession.Host

    override fun sessionChanged(session: MMSession) = Unit

    override fun sessionEvent(session: MMSession, event: SessionEvent) {
        if (session === current && appActive) return
        session.markAttention()
        val place = session.displayTitle
        val (title, body, tint) = when (event) {
            is SessionEvent.ClaudeNeedsInput -> Triple("Claude čeká na odpověď", event.message, Status.attention)
            is SessionEvent.ClaudeDone -> Triple("Claude dokončil práci", event.message, Status.online)
            is SessionEvent.ClaudeFailed -> Triple("Claude narazil na chybu", event.message, Status.offline)
            is SessionEvent.CommandFinished -> {
                val name = MMSession.commandName(event.command)
                val detail = formatDuration(event.seconds) + if (event.code == 0) "" else " · kód ${event.code}"
                if (event.code == 0) Triple("Doběhlo: $name", detail, Status.online) else Triple("Skončilo chybou: $name", detail, Status.offline)
            }
        }
        val text = if (body.isEmpty() || body == place) place else "$place · $body"
        toast = ToastData(title, text, tint, "Přepnout", onTap = { select(session) })
    }

    override fun sessionEnded(session: MMSession, code: Int) {
        if (sessions.size > 1) {
            // Jako v Terminálu: po `exit` se relace zavře.
            close(session, killRemote = false)
        } else {
            session.onNotice("relace skončila")
            session.connection.continueWithNewSession()
        }
    }

    override fun sessionRecordChanged(session: MMSession) {
        session.record.cwd?.let(store::remember)
        save()
    }

    override fun sessionConnected(session: MMSession) {
        val pending = store.pendingKills
        if (pending.isNotEmpty()) {
            session.connection.killRemoteSessions(pending)
            store.pendingKills = emptyList()
        }
    }

    override fun copyToClipboard(text: String) {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(ClipData.newPlainText("MM CLI", text))
    }

    override fun clipboardText(): String? {
        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        return clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
    }

    override fun bell(session: MMSession) {
        if (session !== current) session.markAttention()
    }

    private var lastDesktopError: String? = null

    override fun desktopSnapshot(session: MMSession, rows: List<Pair<String, String>>) {
        if (session !== current) return
        lastDesktopError = null
        syncDesktopTabs(rows)
    }

    override fun desktopError(session: MMSession, reason: String) {
        if (reason == lastDesktopError) return
        lastDesktopError = reason
        toast = ToastData("Synchronizace iTerm2", reason, Status.pending)
    }

    /** Panely iTerm2 na Macu jako relace: nové přibydou, zavřené zmizí, stejné názvy se očíslují. */
    private fun syncDesktopTabs(rows: List<Pair<String, String>>) {
        val config = config ?: return
        val counts = rows.groupingBy { it.second }.eachCount()
        val positions = mutableMapOf<String, Int>()
        val ids = mutableSetOf<String>()
        val added = mutableListOf<MMSession>()
        val existing = sessions.associateBy { it.record.serverID }
        for ((id, name) in rows) {
            val uuid = id.removePrefix("iterm:")
            if (!id.startsWith("iterm:") || runCatching { java.util.UUID.fromString(uuid) }.isFailure || !ids.add(id)) continue
            val tab = existing[id] ?: MMSession(SessionRecord(id), config, this).also { added += it }
            val position = (positions[name] ?: 0) + 1
            positions[name] = position
            val title = name.ifEmpty { "iTerm2" }
            tab.updateDesktopName(if ((counts[name] ?: 0) > 1) "$title · $position" else title)
        }
        val removed = sessions.filter { it.isDesktop && it.record.serverID !in ids }
        if (added.isEmpty() && removed.isEmpty()) return
        val previous = current
        removed.forEach { it.close(killRemote = false) }
        sessions.removeAll(removed)
        sessions.addAll(added)
        added.forEach(::assignToneIfNeeded)
        if (sessions.isEmpty()) {
            val fresh = MMSession(SessionRecord(SessionRecord.newID()), config, this)
            sessions += fresh
            assignToneIfNeeded(fresh)
        }
        selected = sessions.indexOf(previous).takeIf { it >= 0 } ?: minOf(selected, sessions.size - 1)
        updateVisibility()
        save()
    }

    fun later(millis: Long, block: () -> Unit) = main.postDelayed(block, millis)

    companion object {
        const val MAX_SESSIONS = 8

        fun shellQuote(text: String) = "'" + text.replace("'", "'\\''") + "'"

        fun formatDuration(seconds: Long) = when {
            seconds < 60 -> "$seconds s"
            seconds < 3600 -> "${seconds / 60} min ${seconds % 60} s"
            else -> "${seconds / 3600} h ${seconds % 3600 / 60} min"
        }
    }
}
