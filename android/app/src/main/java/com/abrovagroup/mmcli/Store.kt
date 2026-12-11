package com.abrovagroup.mmcli

import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Připojení k Macu. Do telefonu se dostane při instalaci (android/scripts/install-usb.sh) jako
 * záměr s odkazem `mmcli://setup?c=…`; v repozitáři ani v APK není.
 */
data class MacConfig(
    val name: String,
    val port: Int,
    val token: String,
    val pin: String,
    val hosts: List<String>,
) {
    companion object {
        /** `mmcli://setup?c=<base64url JSON>` nebo samotný base64 obsah. */
        fun parse(link: String): MacConfig? = runCatching {
            val encoded = link.substringAfter("c=", link).trim()
            val json = JSONObject(String(Base64.decode(encoded, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)))
            val hosts = json.getJSONArray("hosts").let { array -> List(array.length()) { array.getString(it) } }
            MacConfig(
                name = json.optString("name", "Mac"),
                port = json.getInt("port"),
                token = json.getString("token"),
                pin = json.getString("pin").lowercase(),
                hosts = hosts.filter { it.isNotBlank() },
            ).takeIf { it.token.isNotEmpty() && it.pin.length == 64 && it.hosts.isNotEmpty() }
        }.getOrNull()
    }
}

/** Relace uložená mezi spuštěními. */
data class SessionRecord(
    var serverID: String,
    var name: String? = null,
    var lastTitle: String? = null,
    var cwd: String? = null,
    var prefersReading: Boolean? = null,
    var tone: String? = null,
) {
    fun toJson() = JSONObject().apply {
        put("serverID", serverID)
        name?.let { put("name", it) }
        lastTitle?.let { put("lastTitle", it) }
        cwd?.let { put("cwd", it) }
        prefersReading?.let { put("prefersReading", it) }
        tone?.let { put("tone", it) }
    }

    companion object {
        fun newID() = UUID.randomUUID().toString().lowercase()

        fun fromJson(json: JSONObject) = SessionRecord(
            serverID = json.getString("serverID"),
            name = json.optString("name").ifEmpty { null },
            lastTitle = json.optString("lastTitle").ifEmpty { null },
            cwd = json.optString("cwd").ifEmpty { null },
            prefersReading = if (json.has("prefersReading")) json.getBoolean("prefersReading") else null,
            tone = json.optString("tone").ifEmpty { null },
        )
    }
}

/** Nastavení aplikace a uložené relace (SharedPreferences, jen pro tuto aplikaci). */
class Store(context: Context) {
    private val prefs: SharedPreferences = context.getSharedPreferences("mmcli", Context.MODE_PRIVATE)

    var config: MacConfig?
        get() = prefs.getString("config", null)?.let { MacConfig.parse(it) }
        set(value) {
            if (value == null) {
                prefs.edit().remove("config").apply()
                return
            }
            val json = JSONObject().apply {
                put("name", value.name)
                put("port", value.port)
                put("token", value.token)
                put("pin", value.pin)
                put("hosts", JSONArray(value.hosts))
            }
            val encoded = Base64.encodeToString(json.toString().toByteArray(), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
            prefs.edit().putString("config", encoded).apply()
        }

    // Nastavení, která se mění za běhu, jsou stav Compose.
    var appearance by mutableStateOf(prefs.getString("appearance", "dark") ?: "dark")
        private set
    var fontSize by mutableStateOf(prefs.getFloat("fontSize", 13f))
        private set
    var deadZoneEnabled by mutableStateOf(prefs.getBoolean("deadZoneEnabled", true))
        private set
    var deadZoneWidth by mutableStateOf(prefs.getFloat("deadZoneWidth", 0.5f))
        private set
    /** Výška rohu v dp od horního okraje (na výšku). */
    var deadZoneHeight by mutableStateOf(prefs.getFloat("deadZoneHeight", 116f))
        private set
    var haptics by mutableStateOf(prefs.getBoolean("haptics", true))
        private set

    fun updateAppearance(value: String) { appearance = value; prefs.edit().putString("appearance", value).apply() }
    fun updateFontSize(value: Float) {
        fontSize = value.coerceIn(MIN_FONT, MAX_FONT)
        prefs.edit().putFloat("fontSize", fontSize).apply()
    }
    fun setDeadZone(enabled: Boolean, width: Float = deadZoneWidth, height: Float = deadZoneHeight) {
        deadZoneEnabled = enabled
        deadZoneWidth = width
        deadZoneHeight = height
        prefs.edit().putBoolean("deadZoneEnabled", enabled).putFloat("deadZoneWidth", width).putFloat("deadZoneHeight", height).apply()
    }
    fun updateHaptics(value: Boolean) { haptics = value; prefs.edit().putBoolean("haptics", value).apply() }

    var tipsShown: Int
        get() = prefs.getInt("tipsShown", 0)
        set(value) = prefs.edit().putInt("tipsShown", value).apply()

    var composerDraft: String
        get() = prefs.getString("composerDraft", "") ?: ""
        set(value) = prefs.edit().putString("composerDraft", value).apply()

    fun loadSessions(): Pair<List<SessionRecord>, Int> {
        val list = runCatching {
            val array = JSONArray(prefs.getString("sessions", "[]"))
            List(array.length()) { SessionRecord.fromJson(array.getJSONObject(it)) }
        }.getOrDefault(emptyList()).ifEmpty { listOf(SessionRecord(SessionRecord.newID(), tone = Tone.ruby.id)) }
        val selected = prefs.getInt("selected", 0).coerceIn(0, list.size - 1)
        return list to selected
    }

    fun saveSessions(records: List<SessionRecord>, selected: Int) {
        prefs.edit()
            .putString("sessions", JSONArray(records.map { it.toJson() }).toString())
            .putInt("selected", selected)
            .apply()
    }

    /** Relace zavřených karet, které na Macu ještě běží (zavírala se bez spojení). */
    var pendingKills: List<String>
        get() = prefs.getString("pendingKills", "")!!.split(",").filter { it.isNotEmpty() }
        set(value) = prefs.edit().putString("pendingKills", value.takeLast(20).joinToString(",")).apply()

    /** Naposledy navštívené složky na Macu (nejnovější první). */
    var recentDirectories: List<String>
        get() = runCatching {
            val array = JSONArray(prefs.getString("recentDirectories", "[]"))
            List(array.length()) { array.getString(it) }
        }.getOrDefault(emptyList())
        private set(value) = prefs.edit().putString("recentDirectories", JSONArray(value).toString()).apply()

    fun remember(directory: String) {
        if (directory.isEmpty()) return
        recentDirectories = (listOf(directory) + recentDirectories.filter { it != directory }).take(12)
    }

    companion object {
        const val MIN_FONT = 8f
        const val MAX_FONT = 26f
    }
}
