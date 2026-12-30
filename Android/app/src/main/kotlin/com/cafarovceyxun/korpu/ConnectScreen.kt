package com.cafarovceyxun.korpu

import android.provider.Settings.Global
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExposedDropdownMenuAnchorType
import androidx.compose.material3.ExposedDropdownMenuBox
import androidx.compose.material3.ExposedDropdownMenuDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import java.util.Locale
import kotlin.math.log10
import kotlin.math.sin

object Fmt {
    fun bytes(n: Double): String {
        val units = listOf("B", "KB", "MB", "GB", "TB")
        var v = n.coerceAtLeast(0.0); var i = 0
        while (v >= 1000 && i < units.size - 1) { v /= 1000; i++ }
        return (if (i == 0 || v >= 100) "%.0f" else "%.1f").format(Locale.ROOT, v).replace('.', ',') + " " + units[i]
    }
    fun speed(n: Double) = bytes(n) + "/san"
    fun duration(s: Long): String {
        val t = s.coerceAtLeast(0)
        return if (t >= 3600) "%d:%02d:%02d".format(Locale.ROOT, t / 3600, t / 60 % 60, t % 60) else "%02d:%02d".format(Locale.ROOT, t / 60, t % 60)
    }
    fun country(code: String): String = Locale.Builder().setRegion(code).build().getDisplayCountry(Locale.forLanguageTag("az"))
}

@Composable
fun ConnectScreen(modifier: Modifier, toggle: () -> Unit, addServer: () -> Unit) {
    val s = Session
    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        Arrangement.spacedBy(22.dp), Alignment.CenterHorizontally,
    ) {
        Bridge(s.state, s.samples.lastOrNull()?.let { it.down + it.up } ?: 0.0, s.current?.address ?: "Server")
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(s.state.title, style = MaterialTheme.typography.headlineLarge, fontWeight = FontWeight.SemiBold)
            Text(hint(), color = MaterialTheme.colorScheme.onSurfaceVariant)
            val size = Modifier.widthIn(min = 220.dp).height(52.dp)
            when {
                s.profiles.isEmpty() -> Button(addServer, size) { Text("Server əlavə et") }
                s.busy -> FilledTonalButton(toggle, size, enabled = s.state != State.Stopping) { Text(s.state.action) }
                else -> Button(toggle, size) { Text(s.state.action) }
            }
        }
        if (s.message.isNotEmpty()) Text(s.message, color = MaterialTheme.colorScheme.tertiary, textAlign = TextAlign.Center)
        if (s.profiles.isNotEmpty()) ServerPicker()
        if (s.state == State.On) Traffic()
    }
}

@Composable
private fun hint(): String {
    val s = Session
    var now by remember { mutableLongStateOf(System.currentTimeMillis() / 1000) }
    LaunchedEffect(s.since) { while (s.since > 0) { now = System.currentTimeMillis() / 1000; delay(1000) } }
    return when (s.state) {
        State.Off -> if (s.profiles.isEmpty()) "Başlamaq üçün server lazımdır" else "İnternet VPN-siz, birbaşadır"
        State.On -> if (s.since > 0) Fmt.duration(now - s.since) else " "
        else -> "Server yoxlanılır"
    }
}

/** Telefonla server arasında körpü: ayrılanda arası boşdur, qoşulanda tağ bütövləşir və üzərindən trafik keçir. */
@Composable
private fun Bridge(state: State, speed: Double, server: String) {
    val on = state == State.On
    val busy = state == State.Connecting || state == State.Reconnecting
    val context = LocalContext.current
    val still = remember { Global.getFloat(context.contentResolver, Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }
    var time by remember { mutableDoubleStateOf(0.0) }
    LaunchedEffect(on || busy) { if (!still) while (on || busy) withFrameNanos { time = it / 1e9 } }
    val main = MaterialTheme.colorScheme.primary
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(Modifier.fillMaxWidth().widthIn(max = 560.dp)) {
        Canvas(Modifier.fillMaxWidth().height(116.dp)) {
            val y = size.height - 12.dp.toPx(); val left = 56.dp.toPx(); val right = size.width - left
            fun point(t: Double): Offset {
                val u = 1 - t
                return Offset((u * u * left + 2 * u * t * size.width / 2 + t * t * right).toFloat(), (u * u * y - 2 * u * t * y * 0.72 + t * t * y).toFloat())
            }
            fun arc(from: Double, to: Double, c: Color) = drawPath(Path().apply {
                point(from).let { moveTo(it.x, it.y) }
                for (i in 1..40) point(from + (to - from) * i / 40).let { lineTo(it.x, it.y) }
            }, c, style = Stroke(4.dp.toPx(), cap = StrokeCap.Round))
            drawLine(grey.copy(alpha = if (on) 0.45f else 0.2f), Offset(left, y), Offset(right, y), 2.dp.toPx())
            for (i in 1..15) {
                val t = i / 16.0
                if (!on && t > 0.28 && t < 0.72) continue
                val p = point(t)
                drawLine(if (on) main.copy(alpha = 0.35f) else grey.copy(alpha = 0.2f), p, Offset(p.x, y), 1.dp.toPx())
            }
            if (on) {
                arc(0.0, 1.0, main)
                val n = if (speed < 1000) 1 else (2 + log10(speed).toInt()).coerceAtMost(9)
                if (!still) for (i in 0 until n) {
                    val p = point((time * 0.22 + i.toDouble() / n) % 1)
                    drawCircle(main, 5.5.dp.toPx(), p); drawCircle(Color.White, 3.5.dp.toPx(), p)
                }
            } else {
                val reach = if (busy) 0.30 + 0.17 * (if (still) 1.0 else (sin(time * 3) + 1) / 2) else 0.28
                val c = if (busy) main else grey.copy(alpha = 0.4f)
                arc(0.0, reach, c); arc(1.0, 1 - reach, c)
            }
            for (x in listOf(left, right)) drawCircle(if (on || busy) main else grey, 8.dp.toPx(), Offset(x, y))
        }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.SpaceBetween) {
            for (t in listOf("Bu telefon", server))
                Text(t, Modifier.width(112.dp), grey, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ServerPicker() {
    var open by remember { mutableStateOf(false) }
    val s = Session
    fun title(p: Profile) = "${p.name} · ${p.network.uppercase()}"
    ExposedDropdownMenuBox(open, { open = it && !s.busy }) {
        OutlinedTextField(
            s.current?.let(::title).orEmpty(), {}, readOnly = true, enabled = !s.busy, singleLine = true, label = { Text("Server") },
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(open) },
            modifier = Modifier.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable).fillMaxWidth().widthIn(max = 560.dp),
        )
        ExposedDropdownMenu(open, { open = false }) {
            for (p in s.profiles) DropdownMenuItem({ Text(title(p)) }, { s.select(p.id); open = false })
        }
    }
}

@Composable
private fun Traffic() {
    val s = Session
    val down = MaterialTheme.colorScheme.primary; val up = MaterialTheme.colorScheme.tertiary
    val last = s.samples.lastOrNull() ?: Sample(0.0, 0.0)
    Column(Modifier.fillMaxWidth().widthIn(max = 560.dp), Arrangement.spacedBy(16.dp)) {
        Row {
            Stat("Endirmə", Fmt.speed(last.down), "Cəmi ${Fmt.bytes(s.down.toDouble())}", down, Modifier.weight(1f))
            Stat("Göndərmə", Fmt.speed(last.up), "Cəmi ${Fmt.bytes(s.up.toDouble())}", up, Modifier.weight(1f))
        }
        Row {
            Stat("Gecikmə", if (s.latency > 0) "${s.latency} ms" else "—", "Serverə və geri", null, Modifier.weight(1f))
            Stat("Görünən IP", s.ip.ifEmpty { "—" }, if (s.country.isEmpty()) "Yoxlanılır" else Fmt.country(s.country), null, Modifier.weight(1f))
        }
        val top = (s.samples.maxOfOrNull { maxOf(it.down, it.up) } ?: 0.0).coerceAtLeast(50_000.0) * 1.1
        val grid = MaterialTheme.colorScheme.outlineVariant
        Box {
            Canvas(Modifier.fillMaxWidth().height(110.dp).semantics { contentDescription = "Son bir dəqiqənin sürəti" }) {
                val list = s.samples.toList()
                for (i in 0..2) (size.height * i / 2).let { drawLine(grid, Offset(0f, it), Offset(size.width, it), 1f) }
                if (list.size < 2) return@Canvas
                fun line(v: (Sample) -> Double) = Path().apply {
                    list.forEachIndexed { i, e ->
                        val x = size.width * i / (list.size - 1); val y = (size.height * (1 - v(e) / top)).toFloat()
                        if (i == 0) moveTo(x, y) else lineTo(x, y)
                    }
                }
                drawPath(line { it.down }.apply { lineTo(size.width, size.height); lineTo(0f, size.height); close() }, down.copy(alpha = 0.18f))
                drawPath(line { it.down }, down, style = Stroke(2.dp.toPx())); drawPath(line { it.up }, up, style = Stroke(2.dp.toPx()))
            }
            Text(Fmt.speed(top), Modifier.align(Alignment.TopEnd).padding(4.dp), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.labelSmall)
        }
    }
}

@Composable
private fun Stat(name: String, value: String, sub: String, color: Color?, modifier: Modifier) {
    val grey = MaterialTheme.colorScheme.onSurfaceVariant
    Column(modifier.semantics(mergeDescendants = true) {}) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (color != null) Box(Modifier.size(7.dp).background(color, CircleShape))
            Text(name, color = grey, style = MaterialTheme.typography.bodyMedium)
        }
        SelectionContainer { Text(value, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        Text(sub, color = grey, style = MaterialTheme.typography.bodySmall, maxLines = 1)
    }
}
