package com.cafarovceyxun.korpu

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.Network
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import com.cafarovceyxun.korpu.engine.Engine
import com.cafarovceyxun.korpu.engine.Listener
import java.net.InetAddress
import java.util.concurrent.Executors

/**
 * VPN xidməti. Bütün məntiq ortaq mühərrikdədir (Engine/); bura yalnız sistemlə əlaqədir.
 * Sistem özü də başlada bilər («Həmişə açıq VPN»), ona görə hər şeyi yaddaşdan oxuyur.
 */
class Tunnel : VpnService(), Listener {
    private val main = Handler(Looper.getMainLooper())
    private val work = Executors.newSingleThreadExecutor()
    private var tun: ParcelFileDescriptor? = null
    private var watching = false
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }

    private val network = object : ConnectivityManager.NetworkCallback() {
        private var last: Network? = null
        override fun onAvailable(n: Network) {
            Engine.setOnline(true)
            if (last != null && last != n) Engine.networkChanged()
            last = n
        }
        override fun onLost(n: Network) { if (n == last) Engine.setOnline(false) }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            Session.stopping()
            work.execute { Engine.stop() }
            return START_NOT_STICKY
        }
        notifications.createNotificationChannel(NotificationChannel(STATUS, "VPN vəziyyəti", NotificationManager.IMPORTANCE_LOW))
        notifications.createNotificationChannel(NotificationChannel(DROPS, "Bağlantı qırılanda", NotificationManager.IMPORTANCE_DEFAULT))
        val n = status("Qoşulur…")
        if (Build.VERSION.SDK_INT >= 34) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED) else startForeground(1, n)
        if (!watching) {
            watching = true
            // Tətbiqin özü VPN-dən kənardır, ona görə bu, həmişə əsl şəbəkədir (Wi-Fi və ya mobil).
            getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(network)
        }
        work.execute {
            Engine.remember(noBackupFilesDir.path)
            try { Engine.start(Store(this).request(), this) } catch (e: Exception) { changed("off", e.localizedMessage ?: "Mühərrik işə düşmədi.") }
        }
        return START_STICKY
    }

    /** İstifadəçi başqa VPN açanda və ya icazəni geri alanda. */
    override fun onRevoke() { work.execute { Engine.stop() } }

    override fun onDestroy() {
        if (watching) getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(network)
        work.execute { Engine.stop() }
        work.shutdown()
        super.onDestroy()
    }

    // Mühərrikdən gələn xəbərlər: arxa axında çağırılır.

    override fun changed(state: String, message: String) {
        if (state == "off") { tun?.close(); tun = null }
        main.post {
            Session.changed(state, message)
            when (state) {
                "on" -> notifications.notify(1, status("Qoşulub"))
                "reconnecting" -> {
                    notifications.notify(1, status("Yenidən qoşulur…"))
                    if (message.isNotEmpty() && Store(this).settings.notify)
                        notifications.notify(2, note(DROPS).setContentTitle("VPN qırıldı").setContentText("$message Yenidən qoşulur.").setAutoCancel(true).build())
                }
                "off" -> { stopForeground(STOP_FOREGROUND_REMOVE); stopSelf() }
            }
        }
    }

    override fun openTunnel(): Long {
        val b = Builder().setSession("Körpü").setMtu(Engine.MTU.toInt()).addAddress("198.18.0.1", 30).addRoute("0.0.0.0", 0)
            .addDnsServer(Engine.DNS1).addDnsServer(Engine.DNS2).setConfigureIntent(open())
            .addDisallowedApplication(packageName) // Xray-in serverə bağlantısı tunelə düşməsin
        // IPv6 ünvanı verilmir: belə olanda Android IPv6-nı özü bağlayır və o, kənara sızmır.
        if (Build.VERSION.SDK_INT >= 29) b.setMetered(false)
        if (Build.VERSION.SDK_INT >= 33) // ev şəbəkəsi (printer, televizor) birbaşa qalır
            for ((ip, bits) in listOf("10.0.0.0" to 8, "172.16.0.0" to 12, "192.168.0.0" to 16)) b.excludeRoute(IpPrefix(InetAddress.getByName(ip), bits))
        tun = b.establish()
        return tun?.fd?.toLong() ?: -1
    }

    private fun open() = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
    private fun note(channel: String) = Notification.Builder(this, channel).setSmallIcon(R.drawable.bridge).setContentIntent(open())
    private fun status(text: String): Notification {
        val stop = PendingIntent.getService(this, 1, intent(this, STOP), PendingIntent.FLAG_IMMUTABLE)
        return note(STATUS).setContentTitle(text).setOngoing(true).setShowWhen(false)
            .addAction(Notification.Action.Builder(null, "Ayır", stop).build()).build()
    }

    companion object {
        private const val STOP = "stop"
        private const val STATUS = "status"
        private const val DROPS = "drops"
        private fun intent(c: Context, action: String?) = Intent(c, Tunnel::class.java).setAction(action)
        fun start(c: Context) { c.startForegroundService(intent(c, null)) }
        fun stop(c: Context) { c.startService(intent(c, STOP)) }
    }
}
