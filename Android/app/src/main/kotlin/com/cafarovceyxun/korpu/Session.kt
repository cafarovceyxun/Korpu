package com.cafarovceyxun.korpu

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.cafarovceyxun.korpu.engine.Engine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

enum class State(val title: String, val action: String) {
    Off("Ayrılıb", "Qoş"), Connecting("Qoşulur…", "Dayandır"), On("Qoşulub", "Ayır"),
    Reconnecting("Yenidən qoşulur…", "Dayandır"), Stopping("Ayrılır…", "Dayandır"),
}

data class Sample(val down: Double, val up: Double)
data class LogLine(val id: Long, val time: Long, val text: String)

/** Ekranların gördüyü vəziyyət; xidmətlə eyni prosesdədir. Yalnız əsas axından dəyişdirilir. */
object Session {
    private lateinit var store: Store

    var state by mutableStateOf(State.Off); private set
    var profiles by mutableStateOf(emptyList<Profile>()); private set
    var selected by mutableStateOf(""); private set
    var settings by mutableStateOf(Settings()); private set
    var message by mutableStateOf("")
    var active by mutableStateOf(""); private set
    var since by mutableStateOf(0L); private set
    var latency by mutableStateOf(0); private set
    var ip by mutableStateOf(""); private set
    var country by mutableStateOf(""); private set
    var down by mutableStateOf(0L); private set
    var up by mutableStateOf(0L); private set
    val samples = mutableStateListOf<Sample>()
    val log = mutableStateListOf<LogLine>()
    var probing by mutableStateOf(false); private set
    val probes = mutableStateMapOf<String, Int>()

    private var lastPoll = 0L

    val busy get() = state != State.Off
    /** Ekran açıq olmayanda `active` yenilənmir, ona görə seçilmiş server göstərilir. */
    val current get() = profiles.find { it.id == active } ?: profiles.find { it.id == selected }

    fun load(c: Context) {
        if (::store.isInitialized) return
        store = Store(c.applicationContext)
        settings = store.settings
        Engine.remember(c.noBackupFilesDir.path)
        try { profiles = store.load() } catch (e: Exception) { message = "Serverlər oxunmadı: ${e.localizedMessage}" }
        selected = store.selected.takeIf { id -> profiles.any { it.id == id } } ?: profiles.firstOrNull()?.id.orEmpty()
    }

    // Qoşulma

    fun connect(c: Context) {
        if (busy || profiles.isEmpty()) return
        state = State.Connecting
        message = ""
        store.selected = selected
        Tunnel.start(c)
    }

    fun disconnect(c: Context) { if (busy && state != State.Stopping) Tunnel.stop(c) }

    fun stopping() { if (busy) state = State.Stopping; QuickTile.refresh() }

    fun changed(s: String, text: String) {
        if (state == State.Stopping && s != "off") return
        state = when (s) { "connecting" -> State.Connecting; "on" -> State.On; "reconnecting" -> State.Reconnecting; else -> State.Off }
        if (state == State.Off) {
            message = text
            samples.clear()
        } else if (state == State.On) message = ""
        QuickTile.refresh()
    }

    /** Ekran açıq olduqca saniyədə bir çağırılır. */
    suspend fun poll() {
        val j = withContext(Dispatchers.Default) { JSONObject(Engine.status(log.lastOrNull()?.id ?: 0)) }
        active = j.getString("active"); since = j.getLong("since"); latency = j.getInt("latency")
        ip = j.getString("ip"); country = j.getString("country")
        val d = j.getLong("down"); val u = j.getLong("up"); val now = System.nanoTime()
        val seconds = (now - lastPoll) / 1e9
        if (state == State.On && seconds < 3) {
            samples += Sample((d - down).coerceAtLeast(0) / seconds, (u - up).coerceAtLeast(0) / seconds)
            if (samples.size > 60) samples.removeAt(0)
        }
        down = d; up = u; lastPoll = now
        val lines = j.getJSONArray("log")
        val seen = log.lastOrNull()?.id ?: 0
        for (i in 0 until lines.length()) lines.getJSONObject(i).let { l ->
            if (l.getLong("id") > seen) log += LogLine(l.getLong("id"), l.getLong("time"), l.getString("text"))
        }
        if (log.size > 500) log.removeRange(0, log.size - 500)
    }

    fun clearLog() { Engine.clearLog(); log.clear() }

    // Serverlər

    fun select(id: String) { if (!busy) { selected = id; store.selected = id } }
    fun change(s: Settings) { settings = s; store.settings = s }

    /** Tətbiq VPN-dən kənar olduğu üçün qoşulu vaxtı da düzgün ölçür. */
    suspend fun probeAll() {
        if (probing) return
        probing = true
        val r = withContext(Dispatchers.IO) { JSONObject(Engine.probe(profiles.json())) }
        probes.clear()
        for (id in r.keys()) probes[id] = r.getInt(id)
        probing = false
    }

    /** Əlavə olunan serverlərin sayı və istifadəçiyə göstəriləcək mətn. */
    fun importLinks(text: String): Pair<Int, String> {
        val r = JSONObject(Engine.parseLinks(text))
        val found = profiles(r.getJSONArray("profiles"))
        val new = found.filter { n -> profiles.none { it.same(n) } }
        return when {
            found.isEmpty() -> 0 to r.getString("error")
            new.isEmpty() -> 0 to "Bu server artıq siyahıdadır."
            !update(profiles + new) -> 0 to message
            else -> new.size to if (new.size == 1) "«${new[0].name}» əlavə olundu." else "${new.size} server əlavə olundu."
        }
    }

    fun upsert(p: Profile): Boolean {
        probes.remove(p.id)
        return update(if (profiles.any { it.id == p.id }) profiles.map { if (it.id == p.id) p else it } else profiles + p)
    }

    fun remove(p: Profile) = update(profiles.filter { it.id != p.id })

    fun moveAll(domain: String): Boolean { probes.clear(); return update(profiles.map { it.moved(domain) }) }

    private fun update(list: List<Profile>): Boolean {
        try { store.save(list) } catch (e: Exception) { message = "Serverlər saxlanmadı: ${e.localizedMessage}"; return false }
        profiles = list
        if (list.none { it.id == selected }) { selected = list.firstOrNull()?.id.orEmpty(); store.selected = selected }
        return true
    }
}
