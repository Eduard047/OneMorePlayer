package app.onemore.player.data

import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.io.File

/** The content identity of real files, and the store around it, including version 1.0's data. */
@RunWith(RobolectricTestRunner::class)
class IdentityStoreTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val context = RuntimeEnvironment.getApplication()
    private val identifier = FileContentIdentifier(context)

    private fun file(name: String, size: Int, seed: Int): String {
        val file = File(folder.root, name)
        file.writeBytes(ByteArray(size) { (it * 31 + seed + it / 65_536).toByte() })
        return Uri.fromFile(file).toString()
    }

    @Test
    fun aCopyUnderAnotherNameHasTheSameIdentity() {
        val original = identifier.identify(file("a.mp4", 300_000, 1))
        assertNotNull(original)
        assertEquals(original, identifier.identify(file("Переименованное #1.mp4", 300_000, 1)))
        assert(original != identifier.identify(file("b.mp4", 300_000, 2)))
        assert(original != identifier.identify(file("c.mp4", 300_001, 1)))
        assertNotNull("smaller than one chunk", identifier.identify(file("small.mp4", 100, 1)))
    }

    @Test
    fun onlyTheEndsAreRead() {
        val first = File(folder.root, "1.bin").apply { writeBytes(ByteArray(400_000)) }
        val second = File(folder.root, "2.bin").apply { writeBytes(ByteArray(400_000).also { it[200_000] = 1 }) }
        val third = File(folder.root, "3.bin").apply { writeBytes(ByteArray(400_000).also { it[399_999] = 1 }) }
        fun id(f: File) = identifier.identify(Uri.fromFile(f).toString())
        assertEquals(id(first), id(second))
        assert(id(first) != id(third))
    }

    @Test
    fun whatCannotBeReadHasNoIdentity() {
        assertNull(identifier.identify(Uri.fromFile(File(folder.root, "no.mp4")).toString()))
        assertNull(identifier.identify("content://nowhere/1"))
        assertNull(identifier.identify(file("empty.mp4", 0, 0)))
    }

    /** The database exactly as version 1.0 created and filled it. */
    private fun versionOne(name: String) {
        val path = context.getDatabasePath(name)
        path.parentFile!!.mkdirs()
        val db = SQLiteDatabase.openOrCreateDatabase(path, null)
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
        db.execSQL(
            "INSERT INTO progress VALUES('f:1000:a.mp4','content://media/1','a.mp4',1000,900000,600000," +
                "700000,0,5,'content://subs/a.srt',200)",
        )
        db.execSQL("INSERT INTO bookmarks(key, position) VALUES('f:1000:a.mp4', 1234)")
        db.execSQL("INSERT INTO intros VALUES(7, 10000, 70000, 'f:1000:a.mp4')")
        db.version = 1
        db.close()
    }

    @Test
    fun everythingFromVersionOneIsKeptAndFollowsARename() {
        versionOne("old.db")
        val store = ProgressStore(context, "old.db")
        val record = store.find("f:1000:a.mp4", "content://media/1", 1000)!!
        assertEquals(600_000L, record.positionMs)
        assertEquals(700_000L, record.furthestMs)
        assertEquals("content://subs/a.srt", record.subtitleUri)
        assertEquals(200L, record.subtitleShiftMs)
        assertEquals(1234L, store.bookmarks(record.key).single().positionMs)
        assertEquals(70_000L, store.intro(7)!!.endMs)

        // The first launch reads the old records' files.
        assertEquals(1, store.withoutContent().size)
        store.rememberContent(record, "c:1000:abc")
        assertEquals(0, store.withoutContent().size)

        // Later the same file arrives from a messenger under another name and address.
        assertNull(store.find("f:1000:video.mp4", "content://messenger/9", 1000))
        val found = store.identify("f:1000:video.mp4", "content://messenger/9", 1000, "c:1000:abc")
        assertEquals("f:1000:a.mp4", found.key)
        assertEquals(600_000L, found.record!!.positionMs)
        // And the new name is now known without reading the file.
        assertEquals(600_000L, store.find("f:1000:video.mp4", "content://x", 1000)!!.positionMs)
        store.close()
    }

    @Test
    fun contentOfAnotherSizeIsNotAttachedToAnOldRecord() {
        versionOne("other.db")
        val store = ProgressStore(context, "other.db")
        val record = store.row("f:1000:a.mp4")!!
        store.rememberContent(record, "c:999:abc")
        assertNull(store.alias("c:999:abc"))
        store.close()
    }

    @Test
    fun mergingKeepsTheLatestPlaceAndEveryBookmark() {
        val store = ProgressStore(context, "merge.db")
        store.save(Record("f:5:a.mp4", "content://1", "a.mp4", 5, positionMs = 100_000, furthestMs = 900_000, playedAt = 1))
        store.identify("f:5:a.mp4", "content://1", 5, "c:5:x")
        store.addBookmark("f:5:a.mp4", 1)
        // The copy was watched later by a version that did not know they are one file.
        store.save(Record("f:5:b.mp4", "content://2", "b.mp4", 5, positionMs = 200_000, watched = true, playedAt = 2))
        store.addBookmark("f:5:b.mp4", 2)
        val result = store.identify("f:5:b.mp4", "content://2", 5, "c:5:x")
        assertEquals("f:5:b.mp4", result.key)
        assertEquals(200_000L, result.record!!.positionMs)
        assertEquals(900_000L, result.record!!.furthestMs)
        assertEquals(listOf(1L, 2L), store.bookmarks(result.key).map { it.positionMs })
        assertEquals(1, store.all().size)
        assertEquals(200_000L, store.find("f:5:a.mp4", "content://1", 5)!!.positionMs)
        store.close()
    }

    @Test
    fun folderChoicesSurviveAReopening() {
        val memory = app.onemore.player.core.FolderMemory(
            audioLanguage = "ru",
            subtitlesOn = false,
            shiftMs = -300,
            speed = 1.25f,
            zoom = app.onemore.player.core.ZoomMode.FILL,
            tree = "content://tree",
            offered = true,
        )
        // Not `use`: the helper is only AutoCloseable from Android 10.
        ProgressStore(context, "folders.db").run {
            saveFolder(3, memory)
            close()
        }
        ProgressStore(context, "folders.db").run {
            assertEquals(memory, folder(3))
            assertEquals(app.onemore.player.core.FolderMemory(), folder(4))
            close()
        }
    }
}
