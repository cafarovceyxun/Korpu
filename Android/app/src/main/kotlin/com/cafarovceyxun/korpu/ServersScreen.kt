package com.cafarovceyxun.korpu

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.PersistableBundle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.cafarovceyxun.korpu.engine.Engine
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import kotlinx.coroutines.launch

object QR {
    fun make(text: String): Bitmap {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0)
        return Bitmap.createBitmap(IntArray(m.width * m.height) { if (m[it % m.width, it / m.width]) 0xFF000000.toInt() else -1 }, m.width, m.height, Bitmap.Config.ARGB_8888)
    }
    fun read(c: Context, uri: Uri): String? = runCatching {
        val b = ImageDecoder.decodeBitmap(ImageDecoder.createSource(c.contentResolver, uri)) { d, info, _ ->
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            d.setTargetSampleSize((maxOf(info.size.width, info.size.height) / 1500).coerceAtLeast(1))
        }
        val px = IntArray(b.width * b.height).also { b.getPixels(it, 0, b.width, 0, 0, b.width, b.height) }
        QRCodeReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(b.width, b.height, px))), mapOf(DecodeHintType.TRY_HARDER to true)).text
    }.getOrNull()
}

/** Link açardır: Android onu pano önbaxışında göstərmir. */
private fun copySecret(c: Context, s: String) {
    val clip = ClipData.newPlainText("Körpü", s)
    clip.description.extras = PersistableBundle().apply { putBoolean(if (android.os.Build.VERSION.SDK_INT >= 33) ClipDescription.EXTRA_IS_SENSITIVE else "android.content.extra.IS_SENSITIVE", true) }
    c.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
}

@Composable
fun Header(title: String, actions: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 12.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.headlineMedium)
        actions()
    }
}

@Composable
fun Empty(title: String, text: String, action: @Composable () -> Unit = {}) {
    Column(Modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(10.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text(title, style = MaterialTheme.typography.titleLarge)
        Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
        action()
    }
}

@Composable
fun ServersScreen(modifier: Modifier, add: () -> Unit) {
    val s = Session
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var editing by remember { mutableStateOf<Profile?>(null) }
    var sharing by remember { mutableStateOf<Profile?>(null) }
    var deleting by remember { mutableStateOf<Profile?>(null) }
    var moving by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf("") }

    Column(modifier.fillMaxSize()) {
        Header("Serverlər") {
            if (s.profiles.isNotEmpty()) TextButton({ scope.launch { s.probeAll() } }, enabled = !s.probing) { Text("Yoxla") }
            var menu by remember { mutableStateOf(false) }
            Box {
                IconButton({ menu = true }) { Icon(Icons.Filled.Add, "Əlavə et") }
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text("Link və ya QR…") }, { menu = false; add() })
                    DropdownMenuItem({ Text("Əl ilə yaz…") }, { menu = false; editing = Profile() })
                    HorizontalDivider()
                    DropdownMenuItem({ Text("Domeni dəyiş…") }, { menu = false; moving = true }, enabled = s.profiles.isNotEmpty() && !s.busy)
                }
            }
        }
        if (s.profiles.isEmpty()) Empty("Server yoxdur", "vless:// linkini yapışdırın, ya da QR kodu skan edin.") { Button(add) { Text("Link və ya QR əlavə et") } }
        else LazyColumn {
            items(s.profiles, { it.id }) { p ->
                Row(Modifier.fillMaxWidth().clickable(!s.busy) { s.select(p.id) }.padding(start = 8.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                    RadioButton(s.selected == p.id, null, Modifier.padding(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(p.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("${p.address} · ${p.kind}", color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    }
                    val ms = s.probes[p.id]
                    if (s.probing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else if (ms != null) Text(if (ms < 0) "Cavab yoxdur" else "$ms ms", color = if (ms < 0) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.primary)
                    var menu by remember { mutableStateOf(false) }
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Filled.MoreVert, "${p.name}: əməliyyatlar") }
                        DropdownMenu(menu, { menu = false }) {
                            val live = s.busy && s.active == p.id
                            DropdownMenuItem({ Text("Düzəlt…") }, { menu = false; editing = p }, enabled = !live)
                            DropdownMenuItem({ Text("QR göstər…") }, { menu = false; sharing = p })
                            DropdownMenuItem({ Text("Linki kopyala") }, {
                                menu = false; copySecret(context, Engine.makeLink(p.json.toString()))
                                note = "Link kopyalandı. Onu olan hər kəs VPN-dən istifadə edə bilər."
                            })
                            DropdownMenuItem({ Text("Sil…") }, { menu = false; deleting = p }, enabled = !live)
                        }
                    }
                }
            }
        }
    }

    editing?.let { EditDialog(it) { editing = null } }
    sharing?.let { p ->
        AlertDialog({ sharing = null }, { TextButton({ sharing = null }) { Text("Bağla") } }, title = { Text(p.name) }, text = {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                val q = remember(p) { QR.make(Engine.makeLink(p.json.toString())).asImageBitmap() }
                Image(q, "Serverin QR kodu", Modifier.size(260.dp).background(Color.White), filterQuality = FilterQuality.None)
                Text("Başqa cihazda Körpü ilə skan edin. Bu QR açardır, başqasına göndərməyin.")
            }
        })
    }
    deleting?.let { p ->
        AlertDialog({ deleting = null }, { TextButton({ s.remove(p); deleting = null }) { Text("Sil", color = MaterialTheme.colorScheme.error) } },
            dismissButton = { TextButton({ deleting = null }) { Text("Ləğv et") } }, title = { Text("«${p.name}» silinsin?") },
            text = { Text("Link başqa yerdə saxlanmayıbsa, geri qaytarmaq olmayacaq.") })
    }
    if (moving) {
        var domain by rememberSaveable { mutableStateOf("") }
        var bad by remember { mutableStateOf(false) }
        AlertDialog({ moving = false }, {
            TextButton({
                val d = domain.trim().lowercase()
                if (!Engine.isDomain(d)) bad = true else { moving = false; if (s.moveAll(d)) note = "Bütün serverlər $d ünvanına keçdi." }
            }) { Text("Dəyiş") }
        }, dismissButton = { TextButton({ moving = false }) { Text("Ləğv et") } }, title = { Text("Bütün serverlərin domenini dəyiş") }, text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Ünvan, SNI və Host birlikdə dəyişir. Domen bloklananda lazım olur.")
                OutlinedTextField(domain, { domain = it; bad = false }, placeholder = { Text("vpn.example.com") }, singleLine = true, isError = bad,
                    supportingText = if (bad) ({ Text("Domen düzgün yazılmayıb.") }) else null, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
            }
        })
    }
    if (note.isNotEmpty()) AlertDialog({ note = "" }, { TextButton({ note = "" }) { Text("Oldu") } }, text = { Text(note) })
}

@Composable
fun ImportDialog(initial: String, close: () -> Unit) {
    val context = LocalContext.current
    var text by rememberSaveable { mutableStateOf(initial) }
    var result by remember { mutableStateOf("") }
    fun add(s: String) { val (n, m) = Session.importLinks(s); if (n > 0) close() else result = m }
    val scan = rememberLauncherForActivityResult(ScanContract()) { r -> r.contents?.let { text = it; add(it) } }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) QR.read(context, uri).let { if (it != null) { text = it; result = "" } else result = "Şəkildə QR kod tapılmadı." }
    }
    AlertDialog(close, { TextButton({ add(text) }, enabled = text.isNotBlank()) { Text("Əlavə et") } },
        dismissButton = { TextButton(close) { Text("Ləğv et") } }, title = { Text("Server əlavə et") }, text = {
            Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(text, { text = it; result = "" }, Modifier.fillMaxWidth(), placeholder = { Text("vless://…") }, minLines = 3, maxLines = 6,
                    textStyle = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace), keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri),
                    supportingText = { Text("Bir neçə link varsa, hər birini ayrı sətirdə yazın.") })
                OutlinedButton({
                    text = context.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty()
                    result = if (text.isBlank()) "Panoda link yoxdur." else ""
                }, Modifier.fillMaxWidth()) { Text("Panodan götür") }
                OutlinedButton({
                    scan.launch(ScanOptions().setDesiredBarcodeFormats(ScanOptions.QR_CODE).setPrompt("QR kodu çərçivəyə salın").setBeepEnabled(false).setOrientationLocked(false))
                }, Modifier.fillMaxWidth()) { Text("QR kodu skan et") }
                OutlinedButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, Modifier.fillMaxWidth()) { Text("QR şəkli seç") }
                if (result.isNotEmpty()) Text(result, color = MaterialTheme.colorScheme.tertiary)
            }
        })
}

@Composable
private fun EditDialog(profile: Profile, close: () -> Unit) {
    var p by remember { mutableStateOf(profile) }
    var port by remember { mutableStateOf(profile.port.toString()) }
    var error by remember { mutableStateOf("") }

    @Composable
    fun field(label: String, value: String, hint: String = "", secret: Boolean = false, type: KeyboardType = KeyboardType.Uri, set: (String) -> Unit) =
        OutlinedTextField(value, set, Modifier.fillMaxWidth(), label = { Text(label) }, placeholder = { Text(hint) }, singleLine = true,
            visualTransformation = if (secret) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = if (secret) KeyboardType.Password else type))

    AlertDialog(close, {
        TextButton({
            val base = p.copy(port = port.toIntOrNull() ?: 0, name = p.name.ifBlank { p.address })
            val sni = p.sni.ifBlank { p.address }
            val n = if (p.isReality) base.copy(host = p.sni, path = "/", mode = "")
            else base.copy(sni = sni, host = p.host.ifBlank { sni }, publicKey = "", shortId = "")
            error = Engine.problem(n.json.toString())
            if (error.isEmpty()) { if (Session.upsert(n)) close() else error = Session.message }
        }) { Text("Saxla") }
    }, dismissButton = { TextButton(close) { Text("Ləğv et") } }, title = { Text(if (profile.address.isEmpty()) "Yeni server" else "Serveri düzəlt") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
            field("Ad", p.name, type = KeyboardType.Text) { p = p.copy(name = it) }
            field("Ünvan", p.address, "vpn.example.com") { p = p.copy(address = it.trim()) }
            field("Port", port, type = KeyboardType.Number) { port = it }
            field("UUID", p.userID, secret = true) { p = p.copy(userID = it.trim()) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((k, t) in listOf("ws" to "WebSocket", "xhttp" to "XHTTP", "tcp" to "Reality")) FilterChip(p.network == k, { p = p.copy(network = k) }, { Text(t) })
            }
            if (p.isReality) {
                field("Açıq açar", p.publicKey) { p = p.copy(publicKey = it.trim()) }
                field("Qısa ID", p.shortId, "Serverdəki kimi") { p = p.copy(shortId = it.trim()) }
                field("Bənzədiyi sayt", p.sni, "example.com") { p = p.copy(sni = it.trim()) }
            } else {
                field("Yol", p.path, secret = true) { p = p.copy(path = it.trim()) }
                field("SNI", p.sni, "Boşdursa ünvanla eynidir") { p = p.copy(sni = it.trim()) }
                field("Host", p.host, "Boşdursa ünvanla eynidir") { p = p.copy(host = it.trim()) }
            }
            if (error.isNotEmpty()) Text(error, color = MaterialTheme.colorScheme.tertiary)
        }
    })
}
