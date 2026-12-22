package app.onemore.player.qa12

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.view.View
import app.onemore.player.core.Bars
import app.onemore.player.core.FolderMemory
import app.onemore.player.core.NoticeKind
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.SortOrder
import app.onemore.player.core.VideoItem
import app.onemore.player.core.ZoomMode
import app.onemore.player.data.FrameGrabber
import app.onemore.player.data.FrameGrabberFactory
import app.onemore.player.ui.Harness
import app.onemore.player.ui.all
import app.onemore.player.ui.picture
import app.onemore.player.ui.player.GestureGuide
import app.onemore.player.ui.player.PlayerActivity
import app.onemore.player.ui.player.VideoLayout
import app.onemore.player.ui.visibleTexts
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Frames of a film with black bars burned in at top and bottom. */
class BarredGrabbers : FrameGrabberFactory {
    var opened = 0
    var closed = 0
    var width = 192
    var height = 108
    override fun open(uri: String): FrameGrabber {
        opened++
        return object : FrameGrabber {
            override fun frame(timeMs: Long, maxWidth: Int, maxHeight: Int, exact: Boolean): Bitmap {
                val b = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
                val c = Canvas(b)
                c.drawColor(Color.BLACK)
                val p = Paint()
                p.color = Color.rgb(150, 120, 90)
                val bar = height * 13 / 108
                c.drawRect(0f, bar.toFloat(), width.toFloat(), (height - bar).toFloat(), p)
                p.color = Color.WHITE
                c.drawCircle((timeMs / 1000 % width).toFloat(), height / 2f, 20f, p)
                return b
            }

            override fun close() {
                closed++
            }
        }
    }
}

@RunWith(RobolectricTestRunner::class)
@org.robolectric.annotation.Config(qualifiers = "w800dp-h360dp-land-xhdpi")
class Qa12Test {
    private fun PlayerActivity.zoom() = window.decorView.all<VideoLayout>().first().zoom
    private fun PlayerActivity.guide() = window.decorView.all<GestureGuide>().first()

    /** A database exactly as version 1.0 created it (PRAGMA user_version 1). */
    private fun oldDatabase(context: Context, v: VideoItem) {
        val file = context.getDatabasePath("progress.db")
        file.parentFile!!.mkdirs()
        val db = SQLiteDatabase.openOrCreateDatabase(file, null)
        db.execSQL(
            "CREATE TABLE progress(key TEXT PRIMARY KEY, uri TEXT NOT NULL, name TEXT NOT NULL, " +
                "size INTEGER NOT NULL, duration INTEGER NOT NULL, position INTEGER NOT NULL, " +
                "furthest INTEGER NOT NULL, watched INTEGER NOT NULL, played INTEGER NOT NULL, " +
                "sub_uri TEXT, sub_shift INTEGER NOT NULL)",
        )
        db.execSQL("CREATE INDEX progress_uri ON progress(uri)")
        db.execSQL("CREATE TABLE bookmarks(id INTEGER PRIMARY KEY, key TEXT NOT NULL, position INTEGER NOT NULL)")
        db.execSQL("CREATE INDEX bookmarks_key ON bookmarks(key)")
        db.execSQL(
            "CREATE TABLE intros(folder INTEGER PRIMARY KEY, start_ms INTEGER NOT NULL, " +
                "end_ms INTEGER NOT NULL, source TEXT NOT NULL)",
        )
        val key = ProgressKey.of(v.uri, v.name, v.sizeBytes)
        db.execSQL(
            "INSERT INTO progress VALUES(?,?,?,?,?,?,?,0,?,NULL,0)",
            arrayOf<Any>(key, v.uri, v.name, v.sizeBytes, v.durationMs, 754_000L, 800_000L, System.currentTimeMillis() - 60_000),
        )
        db.execSQL("INSERT INTO bookmarks(key, position) VALUES(?, ?)", arrayOf<Any>(key, 100_000L))
        db.execSQL("INSERT INTO intros VALUES(?, 10000, 70000, ?)", arrayOf<Any>(v.folderId, key))
        db.version = 1
        db.close()
    }

    @Test
    fun upgradeFrom10KeepsProgressBookmarksIntroAndSettings() {
        val h = Harness()
        val v = h.videos.videos[1]
        h.app.getSharedPreferences("settings", Context.MODE_PRIVATE).edit()
            .putInt("seek_step", 15).putBoolean("background", true).putFloat("speed", 1.5f)
            .putInt("sort", 1).putBoolean("feature_RECAP", false).putFloat("subtitle_scale", 1.4f).commit()
        oldDatabase(h.app, v)
        h.grantVideos()
        h.player(1)
        h.idle(1000)
        assertEquals(754_000L, h.engine.positionMs)
        val c = h.graph.playback!!
        assertEquals(1, c.bookmarks.size)
        assertEquals(10_000L, c.intro!!.startMs)
        assertEquals(1.5f, h.engine.speed)
        assertEquals(15, h.graph.settings.seekStepSec)
        assertEquals(true, h.graph.settings.background)
        assertEquals(SortOrder.NAME, h.graph.settings.sortOrder)
        h.controller.pause().stop()
        val key = ProgressKey.of(v.uri, v.name, v.sizeBytes)
        assertEquals(754_000L, h.graph.store.row(key)!!.positionMs)
        assertEquals(800_000L, h.graph.store.row(key)!!.furthestMs)
    }

    /** First launch of 1.2 by someone who upgrades: the guide covers the resume notice. */
    @Test
    fun resumedNoticeSurvivesTheGestureGuide() {
        val h = Harness()
        h.grantVideos()
        h.graph.settings.guideSeen = false
        h.watchedTwoDaysAgo(1, 754_000)
        h.graph.settings.setEnabled(app.onemore.player.core.Feature.RECAP, false)
        val a = h.player(1)
        assertTrue("guide expected", a.guide().isShowing)
        h.idle(7_000)
        h.tap(a, 900f.coerceAtMost(a.window.decorView.width * 0.5f), 10f)
        h.idle(500)
        val texts = a.visibleTexts()
        assertTrue("no resume notice after the guide: $texts", texts.any { it.startsWith("Продолжено") })
    }

    @Test
    fun guideLeavesByItselfWhileTheVideoPlays() {
        val h = Harness()
        h.grantVideos()
        h.graph.settings.guideSeen = false
        val a = h.player(1)
        assertTrue(a.guide().isShowing)
        h.idle(60_000)
        assertTrue("still covering the playing video after 60 s", !a.guide().isShowing)
    }

    /** "Remove bars" was accepted once; later the user chose a zoom by hand on an episode. */
    @Test
    fun aZoomChosenLaterIsNotReplacedByTheOldBarsAnswer() {
        val h = Harness()
        h.grantVideos()
        val grabbers = BarredGrabbers()
        h.graph.grabbers = grabbers
        val v = h.videos.videos[1]
        h.graph.settings.setBarsChoice(v.folderId, true)
        h.graph.store.saveFolder(v.folderId, FolderMemory(zoom = ZoomMode.FREE, zoomScale = 2f))
        val a = h.player(1)
        assertEquals(ZoomMode.FREE, a.zoom().mode)
        h.idle(5_000)
        assertEquals("scan released", grabbers.opened, grabbers.closed)
        assertEquals("user's zoom 2.0 was replaced, scale=" + a.zoom().scale, ZoomMode.FREE, a.zoom().mode)
    }

    /** The same within one video: the pinch happens before the scan has finished. */
    @Test
    fun aPinchBeforeTheScanEndsIsKept() {
        val h = Harness()
        h.grantVideos()
        h.graph.grabbers = BarredGrabbers()
        val v = h.videos.videos[1]
        h.graph.settings.setBarsChoice(v.folderId, true)
        val a = h.player(1)
        val video = a.window.decorView.all<VideoLayout>().first()
        video.startPinch()
        video.pinch(2f, 0f, 0f)
        h.graph.playback!!.rememberZoom(video.endPinch(), video.zoom.scale)
        h.idle(5_000)
        assertEquals("pinch replaced, scale=" + a.zoom().scale, ZoomMode.FREE, a.zoom().mode)
    }

    @Test
    fun barsOfferAppliesAndIsForgottenOnNextVideo() {
        val h = Harness()
        h.grantVideos()
        val grabbers = BarredGrabbers()
        h.graph.grabbers = grabbers
        val a = h.player(1)
        h.idle(5_000)
        println("OFFER " + a.visibleTexts() + " opened=${grabbers.opened} closed=${grabbers.closed} zoom=${a.zoom().mode}")
        h.graph.playback!!.next()
        h.idle(500)
        println("AFTER NEXT " + a.visibleTexts())
    }

    /** Screen left during the first four seconds of an episode in a folder where bars are removed. */
    @Test
    fun barsAreStillRemovedAfterAQuickGlanceElsewhere() {
        val h = Harness()
        h.grantVideos()
        h.graph.grabbers = BarredGrabbers()
        val v = h.videos.videos[1]
        h.graph.settings.setBarsChoice(v.folderId, true)
        val a = h.player(1)
        h.idle(1_000)
        h.controller.pause().stop()
        h.idle(5_000)
        h.controller.restart().start().resume()
        h.idle(10_000)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
    }

    @Test
    fun control_barsRemovedWhenNobodyLeaves() {
        val h = Harness()
        h.grantVideos()
        h.graph.grabbers = BarredGrabbers()
        val v = h.videos.videos[1]
        h.graph.settings.setBarsChoice(v.folderId, true)
        val a = h.player(1)
        h.idle(10_000)
        assertEquals(ZoomMode.CROP, a.zoom().mode)
        assertTrue(a.zoom().scale > 1.05f)
    }

    /** A video handed over by a file manager: no dimensions are known for a 4K file. */
    @Test
    fun aLargeFileFromAnotherAppGetsNoSecondDecoder() {
        val h = Harness()
        h.grantVideos()
        val grabbers = BarredGrabbers()
        h.graph.grabbers = grabbers
        h.videos.videos = listOf(VideoItem("content://other.files/film.mkv", "film.mkv", sizeBytes = 9_000_000_000, durationMs = 5_400_000))
        h.player(0)
        h.idle(10_000)
        assertEquals("scan decoders opened for a file of unknown size", 0, grabbers.opened)
    }

    /** Subtitles delayed by 5 s: what happens to them after a pause, which rewinds a little. */
    @Test
    fun delayedEmbeddedSubtitlesAfterSeek() {
        val h = Harness()
        h.grantVideos()
        h.player(1)
        val c = h.graph.playback!!
        h.engine.selectTrack(app.onemore.player.engine.TrackKind.TEXT, "t1")
        c.delayEmbedded(5_000)
        h.engine.positionMs = 100_000
        h.engine.cues("line A")
        h.engine.positionMs = 105_100
        println("delayed shown=" + c.shownCues().map { it.text })
        c.delayEmbedded(100)
        println("after +0.1 at 105.1 shown=" + c.shownCues().map { it.text })
        c.seekTo(103_000)
        h.idle(100)
        println("after seek shown=" + c.shownCues().map { it.text })
    }

    @Test
    fun reportHasNoNames() {
        val h = Harness()
        h.grantVideos()
        h.player(1)
        val c = h.graph.playback!!
        h.engine.fail(
            app.onemore.player.engine.EngineError(
                app.onemore.player.core.ErrorKind.entries.first(), "", "ERROR_CODE_IO_UNSPECIFIED FileNotFoundException",
            ),
        )
        h.idle(300)
        val report = h.graph.reports.onDemand()
        println(report)
        assertTrue(!report.contains("тяжкие") && !report.contains("content://"))
        c.pause()
    }
}
