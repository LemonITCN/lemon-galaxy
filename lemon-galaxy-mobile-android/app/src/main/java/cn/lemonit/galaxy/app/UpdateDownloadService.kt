package cn.lemonit.galaxy.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.text.format.Formatter
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ProcessLifecycleOwner
import cn.lemonit.galaxy.GalaxyApplication
import cn.lemonit.galaxy.MainActivity
import cn.lemonit.galaxy.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * 下载更新包时的前台服务：切到别的应用后系统不会冻结或回收本进程，下载照常进行（下载本身在内核里跑，
 * 这里只让进程保持前台优先级，并在通知栏显示进度）。下载结束（成功或失败）自己停下；
 * 结束时应用不在前台的，发一条「已下载好，点此安装」或「下载失败，点此重试」的通知，点开回到应用里的更新框。
 */
class UpdateDownloadService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var watch: Job? = null
    private var lastPercent = -1

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val updates = (application as GalaxyApplication).container.updates
        ensureChannel(this)
        val s = updates.state.value
        // startForegroundService 之后必须马上 startForeground（哪怕下载已经结束），否则系统判应用崩溃
        val first = (s as? UpdateState.Downloading)?.let(::progressNotification)
            ?: NotificationCompat.Builder(this, CHANNEL).setSmallIcon(android.R.drawable.stat_sys_download).setContentTitle(getString(R.string.update_notify_channel)).setSilent(true).build()
        try {
            ServiceCompat.startForeground(
                this, ONGOING_ID, first,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC else 0,
            )
        } catch (e: Exception) {
            // 系统不让开前台服务（极少见）：下载照常在进程里跑，只是切走后可能被冻结
            android.util.Log.w("LemonGalaxy", "更新下载的前台服务没开起来：${e.message}")
            stopSelf()
            return START_NOT_STICKY
        }
        if (watch == null) {
            watch = scope.launch {
                updates.state.collect { st ->
                    if (st is UpdateState.Downloading) {
                        // 通知更新太频繁会被系统丢掉：百分比变了才刷新
                        val pct = if (st.total > 0) (st.done * 100 / st.total).toInt() else -1
                        if (pct != lastPercent) {
                            lastPercent = pct
                            runCatching { NotificationManagerCompat.from(this@UpdateDownloadService).notify(ONGOING_ID, progressNotification(st)) }
                        }
                    } else {
                        finished(st)
                        ServiceCompat.stopForeground(this@UpdateDownloadService, ServiceCompat.STOP_FOREGROUND_REMOVE)
                        stopSelf()
                    }
                }
            }
        }
        return START_NOT_STICKY
    }

    /** Android 15 起 dataSync 前台服务一天最多 6 小时：到了就停（下载接着在进程里跑，下次从断开处续传） */
    override fun onTimeout(startId: Int, fgsType: Int) {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun progressNotification(s: UpdateState.Downloading): Notification {
        val pct = if (s.total > 0) (s.done * 100 / s.total).toInt().coerceIn(0, 100) else 0
        return NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(getString(R.string.update_notify_downloading, s.info.version))
            .setContentText(getString(R.string.update_downloading, Formatter.formatShortFileSize(this, s.done), Formatter.formatShortFileSize(this, s.total)))
            .setProgress(100, pct, s.total <= 0)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(openIntent(this))
            .build()
    }

    /** 下载结束：应用在前台时更新框自己会显示结果，不另发通知 */
    private fun finished(s: UpdateState) {
        val foreground = ProcessLifecycleOwner.get().lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        if (foreground || !NotificationManagerCompat.from(this).areNotificationsEnabled()) return
        val n = when (s) {
            is UpdateState.Downloaded -> NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download_done)
                .setContentTitle(getString(R.string.update_notify_done, s.info.version))
                .setContentText(getString(R.string.update_notify_done_body))
            is UpdateState.Failed -> NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_notify_error)
                .setContentTitle(getString(R.string.update_notify_failed))
                .setContentText(getString(R.string.update_notify_failed_body))
                .setStyle(NotificationCompat.BigTextStyle().bigText(s.message + "\n" + getString(R.string.update_notify_failed_body)))
            else -> return
        }
        runCatching {
            NotificationManagerCompat.from(this).notify(
                RESULT_ID,
                n.setAutoCancel(true).setCategory(NotificationCompat.CATEGORY_STATUS).setContentIntent(openIntent(this)).build(),
            )
        }
    }

    companion object {
        private const val CHANNEL = "updates"
        private const val ONGOING_ID = 7301
        private const val RESULT_ID = 7302
        /** 通知点进来：MainActivity 据此切到设置、打开更新框 */
        const val ACTION_OPEN_UPDATE = "cn.lemonit.galaxy.OPEN_UPDATE"

        /** 开始下载时调用（用户刚点了下载，应用在前台，允许开前台服务） */
        fun start(context: Context) {
            runCatching {
                NotificationManagerCompat.from(context).cancel(RESULT_ID)
                ContextCompat.startForegroundService(context, Intent(context, UpdateDownloadService::class.java))
            }.onFailure { android.util.Log.w("LemonGalaxy", "开更新下载的前台服务失败：${it.message}") }
        }

        private fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel(CHANNEL) != null) return
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, context.getString(R.string.update_notify_channel), NotificationManager.IMPORTANCE_LOW),
            )
        }

        private fun openIntent(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).setAction(ACTION_OPEN_UPDATE).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
