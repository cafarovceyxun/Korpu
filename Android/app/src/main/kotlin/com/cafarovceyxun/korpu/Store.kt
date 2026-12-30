package com.cafarovceyxun.korpu

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Bir VLESS serveri. Linki oxumaq və yoxlamaq mühərrikdədir (Engine/profile.go). */
data class Profile(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val name: String = "",
    val address: String = "",
    val port: Int = 443,
    val userID: String = "",
    val network: String = "ws",
    val path: String = "/",
    val host: String = "",
    val sni: String = "",
    val mode: String = "",
    val fingerprint: String = "",
    val publicKey: String = "", // yalnız Reality
    val shortId: String = "", // yalnız Reality
) {
    constructor(j: JSONObject) : this(
        j.getString("id"), j.getString("name"), j.getString("address"), j.getInt("port"), j.getString("userID"),
        j.getString("network"), j.getString("path"), j.getString("host"), j.getString("sni"), j.optString("mode"), j.optString("fingerprint"),
        j.optString("publicKey"), j.optString("shortId"),
    )

    val json: JSONObject
        get() = JSONObject().put("id", id).put("name", name).put("address", address).put("port", port).put("userID", userID)
            .put("network", network).put("path", path).put("host", host).put("sni", sni).put("mode", mode).put("fingerprint", fingerprint)
            .put("publicKey", publicKey).put("shortId", shortId)

    /** Cloudflare-siz, birbaşa server: `sni` serverin özünü bənzətdiyi saytdır. */
    val isReality get() = network == "tcp"
    val kind get() = if (isReality) "Reality" else network.uppercase()

    /** Domen bloklananda bir addımla keçid: ünvan, SNI və Host birlikdə dəyişir. Reality-yə aid deyil: ünvanı serverin öz IP-sidir. */
    fun moved(domain: String) = if (isReality) this else copy(address = domain, sni = domain, host = domain)
    fun same(p: Profile) = copy(id = p.id, name = p.name) == p
}

fun List<Profile>.json() = JSONArray(map { it.json }).toString()
fun profiles(a: JSONArray) = List(a.length()) { Profile(a.getJSONObject(it)) }

data class Settings(val direct: String = "", val failover: Boolean = true, val connectOnLaunch: Boolean = false, val notify: Boolean = true)

/** Serverlər Android Keystore-dakı açarla şifrələnmiş faylda, qalan ayarlar adi yaddaşdadır. */
class Store(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "profiles"))
    private val prefs = context.getSharedPreferences("settings", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey("profiles", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder("profiles", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
            )
            generateKey()
        }
    }

    fun load(): List<Profile> {
        if (!file.baseFile.exists()) return emptyList()
        val b = file.readFully()
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, b, 0, 12))
        return profiles(JSONArray(String(c.doFinal(b, 12, b.size - 12))))
    }

    fun save(list: List<Profile>) {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val data = c.iv + c.doFinal(list.json().toByteArray())
        val out = file.startWrite()
        try {
            out.write(data)
            file.finishWrite(out)
        } catch (e: Exception) {
            file.failWrite(out)
            throw e
        }
    }

    var selected: String
        get() = prefs.getString("selected", "")!!
        set(v) = prefs.edit().putString("selected", v).apply()

    var settings: Settings
        get() = Settings(
            prefs.getString("direct", "")!!, prefs.getBoolean("failover", true),
            prefs.getBoolean("connectOnLaunch", false), prefs.getBoolean("notify", true),
        )
        set(s) = prefs.edit().putString("direct", s.direct).putBoolean("failover", s.failover)
            .putBoolean("connectOnLaunch", s.connectOnLaunch).putBoolean("notify", s.notify).apply()

    /** Mühərrikin Start sorğusu. */
    fun request(): String = JSONObject().put("profiles", JSONArray(load().map { it.json })).put("selected", selected)
        .put("failover", settings.failover).put("direct", settings.direct).toString()
}
