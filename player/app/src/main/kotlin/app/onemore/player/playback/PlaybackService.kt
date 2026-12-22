package app.onemore.player.playback

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.os.Build
import android.os.IBinder
import android.widget.Toast
import app.onemore.player.R
import app.onemore.player.graph
import app.onemore.player.ui.library.LibraryActivity
import app.onemore.player.ui.player.PlayerActivity

/** Keeps playback alive with the screen off, with the media notification it has to show. */
class PlaybackService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel(this)
        val controller = graph.playback
        // startForeground must follow startForegroundService even if playback is already gone.
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(NOTIFICATION_ID, build(controller), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(NOTIFICATION_ID, build(controller))
        }
        if (controller == null || !controller.wantsService) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        } else {
            controller.serviceAttached { refresh() }
        }
        return START_NOT_STICKY
    }

    private fun refresh() {
        val controller = graph.playback ?: return
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, build(controller))
    }

    private fun build(controller: PlaybackController?): Notification {
        val builder = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(controller?.item?.title ?: getString(R.string.app_name))
            .setContentText(controller?.item?.folderName.orEmpty())
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
        if (controller == null) return builder.build()
        val playing = controller.isPlayRequested
        builder.setOngoing(playing)
            .setContentIntent(
                PendingIntent.getActivity(
                    this, 0,
                    Intent(this, PlayerActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
                    PendingIntent.FLAG_IMMUTABLE,
                ),
            )
            .setDeleteIntent(PlaybackActions.pending(this, PlaybackActions.DISMISS))
            .addAction(action(R.drawable.ic_previous, R.string.previous_video, PlaybackActions.PREVIOUS))
            .addAction(action(R.drawable.ic_replay_10, R.string.back_10, PlaybackActions.BACK))
            .addAction(
                if (playing) {
                    action(R.drawable.ic_pause, R.string.pause, PlaybackActions.TOGGLE)
                } else {
                    action(R.drawable.ic_play, R.string.play, PlaybackActions.TOGGLE)
                },
            )
            .addAction(action(R.drawable.ic_forward_10, R.string.forward_10, PlaybackActions.FORWARD))
            .addAction(action(R.drawable.ic_next, R.string.next_video, PlaybackActions.NEXT))
            .style = Notification.MediaStyle()
            .setMediaSession(controller.sessionBridge.token)
            .setShowActionsInCompactView(1, 2, 3)
        controller.sessionBridge.artwork?.let { builder.setLargeIcon(it) }
        return builder.build()
    }

    private fun action(icon: Int, title: Int, action: String): Notification.Action =
        Notification.Action.Builder(
            Icon.createWithResource(this, icon),
            getString(title),
            PlaybackActions.pending(this, action),
        ).build()

    override fun onTaskRemoved(rootIntent: Intent?) {
        graph.playback?.release()
        stopSelf()
    }

    override fun onDestroy() {
        graph.playback?.serviceDetached()
        super.onDestroy()
    }

    private companion object {
        const val NOTIFICATION_ID = 1
    }
}

private const val CHANNEL = "playback"
private const val CLIP_NOTIFICATION_ID = 2
private const val CLIP_SAVING_NOTIFICATION_ID = 3

private fun createChannel(context: Context) {
    val name = context.getString(R.string.channel_playback)
    val channel = NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW)
    channel.setShowBadge(false)
    context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
}

/**
 * Holds the process while a clip is written after the player was left: without it the system may
 * kill the app in the middle. A "short service" needs no further permission; Android 14+ ends it
 * after about three minutes, and what is then lost is said at the next launch.
 */
class ClipService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannel(this)
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(getString(R.string.app_name))
            .setContentText(getString(R.string.clip_saving))
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
        // startForeground must follow startForegroundService even if the clip is already written.
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(CLIP_SAVING_NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)
        } else {
            startForeground(CLIP_SAVING_NOTIFICATION_ID, notification)
        }
        if (graph.savingClips == 0) end() else graph.clipsSaved = ::end
        return START_NOT_STICKY
    }

    private fun end() {
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    /** Android 14+: a short service that is still running a few seconds after this is an ANR. */
    override fun onTimeout(startId: Int) = end()

    override fun onDestroy() {
        graph.clipsSaved = null
        super.onDestroy()
    }
}

/**
 * Says how saving a clip ended when the player cannot. Android 13+ drops the toasts of an app in
 * the background unless it may post notifications: then a notification is used if that has already
 * been allowed, and otherwise the message waits until the app is opened. Nothing is asked for.
 */
fun announceClip(context: Context, text: String) {
    val graph = context.graph
    if (Build.VERSION.SDK_INT < 33 || graph.inForeground()) {
        Toast.makeText(context, text, Toast.LENGTH_LONG).show()
        return
    }
    val manager = context.getSystemService(NotificationManager::class.java)
    if (context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED &&
        manager.areNotificationsEnabled()
    ) {
        createChannel(context)
        if (manager.getNotificationChannel(CHANNEL).importance != NotificationManager.IMPORTANCE_NONE) {
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, LibraryActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_IMMUTABLE,
            )
            val notification = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(context.getString(R.string.app_name))
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            manager.notify(CLIP_NOTIFICATION_ID, notification)
            return
        }
    }
    graph.settings.pendingClipMessage = text
}

/** Buttons of the notification and of the picture-in-picture window. */
class PlaybackActions : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val controller = context.graph.playback ?: return
        if (intent.action == DISMISS) {
            controller.dismiss()
            return
        }
        if (controller.userActive()) return
        when (intent.action) {
            TOGGLE -> controller.togglePlay()
            BACK -> controller.seekBy(-10_000)
            FORWARD -> controller.seekBy(10_000)
            PREVIOUS -> controller.previous()
            NEXT -> controller.next()
        }
    }

    companion object {
        const val TOGGLE = "toggle"
        const val BACK = "back"
        const val FORWARD = "forward"
        const val PREVIOUS = "previous"
        const val NEXT = "next"
        const val DISMISS = "dismiss"

        fun pending(context: Context, action: String): PendingIntent = PendingIntent.getBroadcast(
            context,
            action.hashCode(),
            Intent(context, PlaybackActions::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }
}
