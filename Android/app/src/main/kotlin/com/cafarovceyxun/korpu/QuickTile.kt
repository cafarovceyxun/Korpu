package com.cafarovceyxun.korpu

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

/** Bildiriş panelindəki düymə: tətbiqi açmadan qoşur və ayırır. */
class QuickTile : TileService() {
    override fun onStartListening() {
        Session.load(this)
        live = this
        show()
    }

    override fun onStopListening() { live = null }

    override fun onClick() {
        Session.load(this)
        when {
            // Kilidli telefonda VPN-i yalnız sahibi söndürə bilsin.
            Session.busy -> if (isLocked) unlockAndRun { Session.disconnect(this) } else Session.disconnect(this)
            // Server yoxdursa və ya sistem icazəsi verilməyibsə, bunu yalnız tətbiqin özü həll edə bilər.
            Session.profiles.isEmpty() || VpnService.prepare(this) != null -> open()
            else -> Session.connect(this)
        }
        show()
    }

    private fun show() {
        val t = qsTile ?: return
        val s = Session.state
        t.state = if (s == State.Off) Tile.STATE_INACTIVE else Tile.STATE_ACTIVE
        t.label = "Körpü"
        t.icon = Icon.createWithResource(this, R.drawable.bridge)
        if (Build.VERSION.SDK_INT >= 29) t.subtitle = if (s == State.On) Session.current?.name ?: s.title else s.title
        t.contentDescription = "Körpü: ${s.title}"
        t.updateTile()
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun open() {
        requested = true
        val i = Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 2, i, PendingIntent.FLAG_IMMUTABLE))
        else @Suppress("DEPRECATION") startActivityAndCollapse(i)
    }

    companion object {
        @SuppressLint("StaticFieldLeak") // yalnız panel açıq olanda, onStopListening-də silinir
        private var live: QuickTile? = null

        /** Düymədən tətbiqə: açılan kimi qoş. Intent ilə ötürülmür, yoxsa bunu başqa tətbiq də göndərə bilərdi. */
        private var requested = false
        fun takeRequest() = requested.also { requested = false }

        fun refresh() { live?.show() }

        /** Android 13+: düyməni panelə əlavə etməyi sistem özü soruşur. */
        fun offer(c: Context) {
            if (Build.VERSION.SDK_INT >= 33) c.getSystemService(StatusBarManager::class.java).requestAddTileService(
                ComponentName(c, QuickTile::class.java), "Körpü", Icon.createWithResource(c, R.drawable.bridge), c.mainExecutor) {}
        }
    }
}
