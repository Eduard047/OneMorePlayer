package app.onemore.player.ui

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.TextView
import app.onemore.player.App
import app.onemore.player.Graph
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.Recap
import app.onemore.player.core.VideoItem
import app.onemore.player.data.Record
import app.onemore.player.engine.EngineFactory
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.VideoLayout
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.shadows.ShadowChoreographer
import java.io.File
import java.time.Duration

/** The app with every outside dependency replaced. */
class Harness {
    val app = RuntimeEnvironment.getApplication() as App
    val graph: Graph = app.graph
    val engine = FakeEngine()
    val effects = FakeEffects()
    val videos = FakeVideos(sampleVideos())

    /** Of the last [player], for driving the activity lifecycle. */
    lateinit var controller: ActivityController<PlayerActivity>

    init {
        graph.engineFactory = EngineFactory { engine }
        graph.videos = videos
        graph.thumbnails = FakeThumbnails()
        graph.grabbers = FakeGrabbers()
        graph.effects = { effects }
        graph.clips = FakeClips()
        graph.io = DirectExecutor()
        graph.frameWorker = DirectExecutor()
        graph.thumbnailWorker = DirectExecutor()
        graph.clipWorker = DirectExecutor()
        graph.fileWorker = DirectExecutor()
        // Hints would cover parts of the screenshots; one test turns them back on.
        graph.hintShown = true
        // The first-video gesture overlay likewise; its own tests turn it back on.
        graph.settings.guideSeen = true
    }

    fun grantVideos() = shadowOf(app).grantPermissions(
        Manifest.permission.READ_MEDIA_VIDEO,
        Manifest.permission.READ_EXTERNAL_STORAGE,
    )

    /** A record for library video [index], last opened two days ago. */
    fun watchedTwoDaysAgo(index: Int, positionMs: Long) {
        val video = videos.videos[index]
        graph.store.save(
            Record(
                key = ProgressKey.of(video.uri, video.name, video.sizeBytes),
                uri = video.uri,
                name = video.name,
                sizeBytes = video.sizeBytes,
                durationMs = video.durationMs,
                positionMs = positionMs,
                furthestMs = positionMs,
                playedAt = graph.clock.wallMs() - 2 * Recap.AWAY_MS,
            ),
        )
    }

    /** Makes a small subtitle file readable through the content resolver and returns its URI. */
    fun registerSubtitles(): String {
        val uri = "content://subtitles/episode.srt"
        val lines = listOf(
            "00:01:01,000 --> 00:01:04,000\nМеня зовут Уолтер Хартвелл Уайт.",
            "00:05:12,000 --> 00:05:15,500\nХимия — это наука о превращениях.",
            "00:12:34,000 --> 00:12:37,000\nСкажи моё имя.",
            "00:31:40,000 --> 00:31:43,000\nЯ тот, кто стучит.",
        )
        val text = lines.mapIndexed { i, line -> "${i + 1}\n$line\n" }.joinToString("\n")
        shadowOf(app.contentResolver).registerInputStreamSupplier(Uri.parse(uri)) {
            text.byteInputStream()
        }
        return uri
    }

    /**
     * Advances in steps: in one long jump, work that reschedules itself (animations, the playback
     * ticker) only runs once. Long waits use coarser steps.
     */
    fun idle(ms: Long = 50) {
        val looper = shadowOf(Looper.getMainLooper())
        var left = ms
        while (left > 0) {
            val step = minOf(left, if (left > 2_000) 200L else 16L)
            looper.idleFor(Duration.ofMillis(step))
            left -= step
        }
    }

    fun player(index: Int = 0): PlayerActivity {
        // Frames follow the test clock, or an endless animation would make idle() run for ever.
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        graph.handoff = videos.videos.filter { it.folderId == videos.videos[index].folderId }
        val intent = Intent(app, PlayerActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .setData(Uri.parse(videos.videos[index].uri))
        controller = Robolectric.buildActivity(PlayerActivity::class.java, intent).setup()
        idle(400)
        return controller.get()
    }

    private fun send(activity: Activity, down: Long, action: Int, x: Float, y: Float) {
        val event = MotionEvent.obtain(down, SystemClock.uptimeMillis(), action, x, y, 0)
        activity.dispatchTouchEvent(event)
        event.recycle()
    }

    fun tap(activity: Activity, x: Float, y: Float) {
        val down = SystemClock.uptimeMillis()
        send(activity, down, MotionEvent.ACTION_DOWN, x, y)
        idle(60)
        send(activity, down, MotionEvent.ACTION_UP, x, y)
    }

    /** Presses at the start, moves in steps to the end; [lift] false leaves the finger down. */
    fun drag(activity: Activity, x: Float, y: Float, dx: Float, dy: Float, lift: Boolean = true): Long {
        val down = SystemClock.uptimeMillis()
        send(activity, down, MotionEvent.ACTION_DOWN, x, y)
        for (i in 1..8) {
            idle(16)
            send(activity, down, MotionEvent.ACTION_MOVE, x + dx * i / 8, y + dy * i / 8)
        }
        if (lift) send(activity, down, MotionEvent.ACTION_UP, x + dx, y + dy)
        return down
    }

    fun cancel(activity: Activity, down: Long) = send(activity, down, MotionEvent.ACTION_CANCEL, 0f, 0f)

    fun release(activity: Activity, down: Long, x: Float, y: Float) = send(activity, down, MotionEvent.ACTION_UP, x, y)

    fun press(activity: Activity, x: Float, y: Float): Long {
        val down = SystemClock.uptimeMillis()
        send(activity, down, MotionEvent.ACTION_DOWN, x, y)
        return down
    }

    fun shot(activity: Activity, name: String) {
        val root = activity.window.decorView
        // A surface draws nothing here; a picture over it shows what is readable above a video.
        root.all<VideoLayout>().firstOrNull()?.let { video ->
            val parent = video.parent as ViewGroup
            if (parent.all<ImageView>().none { it.tag == "still" }) {
                val still = ImageView(activity)
                still.tag = "still"
                still.setImageBitmap(picture(3, 640, 360))
                still.scaleType = ImageView.ScaleType.FIT_CENTER
                parent.addView(still, parent.indexOfChild(video) + 1, ViewGroup.LayoutParams(-1, -1))
                idle(32)
            }
        }
        val bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
        root.draw(Canvas(bitmap))
        val directory = File(System.getProperty("test.outputDir") ?: "build/screenshots")
        directory.mkdirs()
        File(directory, "$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    fun sampleVideos(): List<VideoItem> {
        fun video(id: Int, name: String, folder: Long, folderName: String, seconds: Long, size: Long, age: Long) =
            VideoItem(
                uri = "content://media/external/video/media/$id",
                name = name,
                sizeBytes = size,
                durationMs = seconds * 1000,
                addedSec = System.currentTimeMillis() / 1000 - age * 86_400,
                folderId = folder,
                folderName = folderName,
                width = 1920,
                height = 1080,
            )
        return listOf(
            video(1, "Во все тяжкие S01E02.mkv", 1, "Сериалы", 2900, 1_300_000_000, 1),
            video(2, "Во все тяжкие S01E01.mkv", 1, "Сериалы", 3480, 1_500_000_000, 2),
            video(3, "Во все тяжкие S01E03.mkv", 1, "Сериалы", 2880, 1_200_000_000, 3),
            video(4, "VID_20261201_183000.mp4", 2, "Camera", 42, 88_000_000, 10),
            video(5, "Лекция по математическому анализу, часть вторая — пределы и непрерывность.mp4", 3, "Download", 5400, 734_000_000, 30),
            video(6, "Отпуск на Байкале.mp4", 2, "Camera", 615, 2_100_000_000, 45),
        )
    }
}

/** All views of a type below [this], in drawing order. */
inline fun <reified T : View> View.all(): List<T> {
    val found = mutableListOf<T>()
    val queue = ArrayDeque<View>()
    queue.add(this)
    while (queue.isNotEmpty()) {
        val view = queue.removeFirst()
        if (view is T) found.add(view)
        if (view is ViewGroup) for (i in 0 until view.childCount) queue.add(view.getChildAt(i))
    }
    return found
}

/** Texts a user can currently see. */
fun Activity.visibleTexts(): List<String> =
    window.decorView.all<TextView>().filter { it.isShown }.map { it.text.toString() }

fun Activity.byDescription(description: String): View =
    window.decorView.all<View>().first { it.contentDescription == description && it.isShown }

fun Activity.byText(text: String): View {
    var view: View = window.decorView.all<TextView>().first { it.text.toString() == text && it.isShown }
    while (!view.isClickable) view = view.parent as View
    return view
}
