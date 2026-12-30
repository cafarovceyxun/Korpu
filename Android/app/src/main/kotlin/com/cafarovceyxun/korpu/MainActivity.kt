package com.cafarovceyxun.korpu

import android.Manifest
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.res.painterResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay

class MainActivity : ComponentActivity() {
    /** Başqa tətbiqdə toxunulan vless:// linki: server yalnız istifadəçi təsdiqləyəndə əlavə olunur. */
    private var link by mutableStateOf<String?>(null)

    private val askVpn = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (it.resultCode == RESULT_OK) Session.connect(this)
        else Session.message = "VPN icazəsi verilmədi. Yenidən «Qoş» basıb icazə verin."
    }
    private val askNotify = registerForActivityResult(ActivityResultContracts.RequestPermission()) { prepare() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        Session.load(this)
        if (savedInstanceState == null) {
            link = intent.dataString
            if (Session.settings.connectOnLaunch || QuickTile.takeRequest()) connect()
        }
        setContent { AppTheme { Root(link, { link = it }, ::toggle) } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.dataString?.let { link = it }
        if (QuickTile.takeRequest()) connect()
    }

    private fun toggle() = if (Session.busy) Session.disconnect(this) else connect()

    private fun connect() {
        if (Session.busy || Session.profiles.isEmpty()) return
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED &&
            !getPreferences(MODE_PRIVATE).getBoolean("asked", false)
        ) {
            getPreferences(MODE_PRIVATE).edit().putBoolean("asked", true).apply()
            askNotify.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else prepare()
    }

    private fun prepare() { VpnService.prepare(this)?.let(askVpn::launch) ?: Session.connect(this) }
}

@Composable
private fun Root(link: String?, setLink: (String?) -> Unit, toggle: () -> Unit) {
    var page by rememberSaveable { mutableIntStateOf(0) }
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner) {
        owner.repeatOnLifecycle(Lifecycle.State.STARTED) { while (true) { Session.poll(); delay(1000) } }
    }
    Scaffold(bottomBar = {
        NavigationBar {
            val icons = listOf(painterResource(R.drawable.bridge), painterResource(R.drawable.servers), painterResource(R.drawable.log), rememberVectorPainter(Icons.Filled.Settings))
            listOf("Bağlantı", "Serverlər", "Jurnal", "Ayarlar").forEachIndexed { i, t ->
                NavigationBarItem(page == i, { page = i }, { Icon(icons[i], null) }, label = { Text(t) })
            }
        }
    }) { inset ->
        val m = Modifier.padding(inset)
        when (page) {
            0 -> ConnectScreen(m, toggle) { setLink("") }
            1 -> ServersScreen(m) { setLink("") }
            2 -> LogScreen(m)
            else -> SettingsScreen(m)
        }
    }
    if (link != null) ImportDialog(link) { setLink(null) }
}

/** Körpü-nün rəngləri Mac və iOS-dakı ilə eynidir (App/Theme.swift). */
@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val scheme = if (dark) darkColorScheme(
        primary = Color(0xFF4FCCBA), onPrimary = Color(0xFF00332D), secondaryContainer = Color(0xFF1E4741), onSecondaryContainer = Color(0xFFC4F0E8),
        tertiary = Color(0xFFFAB866), background = Color(0xFF111615), surface = Color(0xFF111615), surfaceContainer = Color(0xFF1A2120), surfaceContainerHigh = Color(0xFF232B2A),
    ) else lightColorScheme(
        primary = Color(0xFF057A73), onPrimary = Color.White, secondaryContainer = Color(0xFFCBE9E4), onSecondaryContainer = Color(0xFF00332D),
        tertiary = Color(0xFFA85505), background = Color(0xFFF8FAF9), surface = Color(0xFFF8FAF9), surfaceContainer = Color(0xFFECF1EF), surfaceContainerHigh = Color(0xFFE4EAE8),
    )
    MaterialTheme(scheme, content = content)
}
