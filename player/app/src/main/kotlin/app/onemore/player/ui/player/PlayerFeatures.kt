package app.onemore.player.ui.player

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.View
import app.onemore.player.Graph
import app.onemore.player.R
import app.onemore.player.core.ClipRules
import app.onemore.player.core.Feature
import app.onemore.player.core.NoticeKind
import app.onemore.player.core.formatTime
import app.onemore.player.data.ClipResult
import app.onemore.player.data.FrameLoader
import app.onemore.player.data.Snapshots
import app.onemore.player.playback.PlaybackController
import app.onemore.player.ui.common.dp
import java.io.File

/** Film map, recap strip, line search, frame previews, snapshots and sharing. */
class PlayerFeatures(
    private val activity: Activity,
    private val graph: Graph,
    private val screen: PlayerScreen,
    private val playback: () -> PlaybackController,
) {
    private var loader: FrameLoader? = null

    /** One decoder for previews, the film map and the recap: weak phones cannot afford more. */
    private fun frames(): FrameLoader? {
        val item = playback().item ?: return null
        loader?.let { if (it.uri == item.uri) return it }
        loader?.close()
        return FrameLoader(
            graph.grabbers,
            graph.frameWorker,
            { graph.main.post(it) },
            File(activity.cacheDir, "frames"),
            item.uri,
            playback().itemKey,
            activity.dp(160),
            activity.dp(90),
        ).also { loader = it }
    }

    fun preview(positionMs: Long) {
        val frames = frames() ?: return
        frames.preview(positionMs) { screen.bubble.setFrame(it) }
    }

    /** Drops everything tied to the previous video. */
    fun itemChanged() {
        loader?.close()
        loader = null
        closeRecap()
        screen.bubble.setFrame(null)
    }

    fun release() {
        itemChanged()
        val directory = File(activity.cacheDir, "frames")
        if (!graph.io.isShutdown) graph.io.execute { FrameLoader.trim(directory) }
    }

    fun showFilmMap() {
        val controller = playback()
        val frames = frames() ?: return
        val duration = controller.durationMs
        if (duration <= 0) return
        screen.panels.show(
            FilmMapPanel(
                activity,
                frames,
                duration,
                controller.positionMs,
                controller.furthestMs,
                controller.bookmarks.map { it.positionMs },
                graph.settings.filmMapDensity,
                onDensity = { graph.settings.filmMapDensity = it },
                onPick = {
                    screen.panels.close()
                    controller.seekTo(it)
                },
                onClose = { screen.panels.close() },
            ),
        )
    }

    fun showLines() {
        val controller = playback()
        val file = controller.externalFile ?: return
        val track = controller.external ?: return
        screen.panels.show(
            LinesPanel(
                activity,
                file.cues,
                track.shiftMs,
                controller.positionMs,
                onPick = {
                    screen.panels.close()
                    controller.seekTo(it)
                },
                onClose = { screen.panels.close() },
            ),
        )
    }

    fun showRecap(times: List<Long>) {
        if (!graph.settings.isEnabled(Feature.RECAP)) return
        val frames = frames() ?: return
        screen.recap.show(
            times,
            label = { formatTime(it) },
            description = { activity.getString(R.string.recap_frame, formatTime(it)) },
            load = { time, done -> frames.load(time, wanted = { loader === frames }, done = done) },
        )
        screen.notices.claim(NoticeKind.RECAP, RECAP_VISIBLE_MS)
        screen.recap.visibility = if (screen.notices.shown == NoticeKind.RECAP) View.VISIBLE else View.GONE
    }

    fun closeRecap() {
        screen.recap.hide()
        screen.notices.dismiss(NoticeKind.RECAP)
    }

    /** The exact frame from the file; the picture on screen when the file cannot be decoded twice. */
    fun snapshot() {
        val controller = playback()
        val item = controller.item ?: return
        val position = controller.positionMs
        val name = ClipRules.snapshotName(item.title, position)
        graph.frameWorker.execute {
            val bitmap = runCatching {
                val grabber = graph.grabbers.open(item.uri)
                try {
                    grabber.frame(position, 0, 0, exact = true)
                } finally {
                    grabber.close()
                }
            }.getOrNull()
            graph.main.post {
                when {
                    bitmap != null -> save(bitmap, name)
                    // The screen may show another video by now.
                    playback().item?.uri == item.uri -> copyFromScreen(name)
                    else -> failed()
                }
            }
        }
    }

    private fun copyFromScreen(name: String) {
        val surface = screen.video.surface
        if (surface.width <= 0 || surface.height <= 0 || !surface.holder.surface.isValid) return failed()
        val bitmap = Bitmap.createBitmap(surface.width, surface.height, Bitmap.Config.ARGB_8888)
        try {
            PixelCopy.request(
                surface,
                bitmap,
                { result -> if (result == PixelCopy.SUCCESS) save(bitmap, name) else failed() },
                Handler(Looper.getMainLooper()),
            )
        } catch (e: IllegalArgumentException) {
            failed()
        }
    }

    private fun save(bitmap: Bitmap, name: String) {
        graph.io.execute {
            val ok = Snapshots.save(activity.applicationContext, bitmap, name)
            graph.main.post {
                if (!ok) return@post failed()
                val folder = activity.getString(R.string.app_name)
                screen.notices.show(NoticeKind.MESSAGE, activity.getString(R.string.snapshot_saved, folder))
            }
        }
    }

    private fun failed() {
        screen.notices.show(NoticeKind.MESSAGE, activity.getString(R.string.snapshot_failed))
    }

    fun share(result: ClipResult.Done) {
        val uri = result.uri ?: return
        val send = Intent(Intent.ACTION_SEND)
            .setType("video/mp4")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        playback().pause()
        val chooser = Intent.createChooser(send, activity.getString(R.string.share))
        if (Build.VERSION.SDK_INT >= 29) chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        runCatching { activity.startActivity(chooser) }.onFailure {
            screen.notices.show(NoticeKind.MESSAGE, activity.getString(R.string.share_failed))
        }
    }

    private companion object {
        const val RECAP_VISIBLE_MS = 15_000L
    }
}
