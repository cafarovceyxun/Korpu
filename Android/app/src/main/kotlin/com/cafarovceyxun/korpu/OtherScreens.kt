package com.cafarovceyxun.korpu

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Build
import android.provider.Settings as System
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private fun stamp(l: LogLine) = SimpleDateFormat("HH:mm:ss", Locale.ROOT).format(Date(l.time * 1000))

@Composable
fun LogScreen(modifier: Modifier) {
    val log = Session.log
    val context = LocalContext.current
    Column(modifier.fillMaxSize()) {
        Header("Jurnal") {
            if (log.isNotEmpty()) {
                TextButton({ context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Jurnal", log.joinToString("\n") { "${stamp(it)} ${it.text}" })) }) { Text("Kopyala") }
                TextButton({ Session.clearLog() }) { Text("Təmizlə") }
            }
        }
        if (log.isEmpty()) Empty("Jurnal boşdur", "Qoşulma hadisələri və Xray xəbərdarlıqları burada görünəcək.")
        else {
            val state = rememberLazyListState()
            LaunchedEffect(log.lastOrNull()?.id) { if (log.isNotEmpty()) state.scrollToItem(log.size - 1) }
            SelectionContainer {
                LazyColumn(Modifier.fillMaxSize().padding(horizontal = 20.dp), state, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(log, { it.id }) { l ->
                        Column {
                            Text(stamp(l), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.labelSmall, fontFamily = FontFamily.Monospace)
                            Text(l.text, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun SettingsScreen(modifier: Modifier) {
    val s = Session.settings
    val context = LocalContext.current
    val links = LocalUriHandler.current
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Header("Ayarlar")
        Toggle("Körpü açılanda dərhal qoş", s.connectOnLaunch) { Session.change(s.copy(connectOnLaunch = it)) }
        Toggle("Seçilmiş server işləməsə, digərini sına", s.failover) { Session.change(s.copy(failover = it)) }
        Toggle("Bağlantı qırılanda bildiriş göstər", s.notify) { Session.change(s.copy(notify = it)) }
        if (Build.VERSION.SDK_INT >= 33) Item("Bildiriş panelinə düymə əlavə et", "Tətbiqi açmadan qoşmaq və ayırmaq üçün.") { QuickTile.offer(context) }
        Item("Həmişə açıq VPN", "Telefon açılanda qoşulsun, VPN-siz internet bağlansın. Android ayarlarında açılır.") {
            context.startActivity(Intent(System.ACTION_VPN_SETTINGS))
        }
        Column(Modifier.padding(horizontal = 20.dp, vertical = 14.dp), Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(s.direct, { Session.change(s.copy(direct = it)) }, Modifier.fillMaxWidth(), label = { Text("VPN-siz saytlar") }, placeholder = { Text("Məsələn: bank.az") },
                minLines = 2, maxLines = 5, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri))
            Text("Bu saytlar birbaşa açılır, bank və dövlət saytları üçün lazım ola bilər. Bütün .az saytları üçün «az» yazın. Növbəti qoşulmadan işləyir.",
                color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
        Item("Mənbə kodu", "GPL-3.0") { links.openUri("https://github.com/cafarovceyxun/Korpu") }
        Item("Xray-core 26.9.9", "MPL-2.0") { links.openUri("https://github.com/XTLS/Xray-core/tree/v26.9.9") }
    }
}

@Composable
private fun Toggle(title: String, on: Boolean, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = set).padding(horizontal = 20.dp, vertical = 10.dp), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
        Switch(on, null)
    }
}

@Composable
private fun Item(title: String, text: String, click: () -> Unit) {
    Column(Modifier.fillMaxWidth().clickable(onClick = click).padding(horizontal = 20.dp, vertical = 12.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
    }
}
