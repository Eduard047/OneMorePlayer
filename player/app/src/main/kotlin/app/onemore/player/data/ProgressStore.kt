package app.onemore.player.data

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import app.onemore.player.core.ContentKey
import app.onemore.player.core.FolderMemory
import app.onemore.player.core.IdentityRules
import app.onemore.player.core.Intro
import app.onemore.player.core.ProgressKey
import app.onemore.player.core.ZoomMode

data class Record(
    val key: String,
    val uri: String,
    val name: String = "",
    val sizeBytes: Long = 0,
    val durationMs: Long = 0,
    val positionMs: Long = 0,
    val furthestMs: Long = 0,
    val watched: Boolean = false,
    /** Wall time of the last playback, 0 if never opened in the player. */
    val playedAt: Long = 0,
    val subtitleUri: String? = null,
    val subtitleShiftMs: Long = 0,
)

data class Bookmark(val id: Long, val positionMs: Long)

/** A record that may belong to a video; [byName] when name and size agree, not only the address. */
data class Found(val record: Record, val byName: Boolean)

/** The record a video belongs to; [record] is null when nothing was saved for it yet. */
data class Resolution(val key: String, val record: Record?, val differentFile: Boolean)

/**
 * Progress, bookmarks, intros and folder choices. Call from a background thread.
 *
 * Version 2 only adds tables to version 1.0's, so its records stay as they are; further names and
 * the content of a file are aliases of a record's key.
 */
class ProgressStore(context: Context, name: String? = "progress.db") :
    SQLiteOpenHelper(context, name, null, VERSION) {
    override fun onCreate(db: SQLiteDatabase) {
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
        addVersion2(db)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) addVersion2(db)
    }

    private fun addVersion2(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE aliases(alias TEXT PRIMARY KEY, key TEXT NOT NULL)")
        db.execSQL("CREATE INDEX aliases_key ON aliases(key)")
        db.execSQL(
            "CREATE TABLE folders(folder INTEGER PRIMARY KEY, audio_lang TEXT, audio_label TEXT, subs_on INTEGER, " +
                "sub_lang TEXT, sub_label TEXT, sub_shift INTEGER, speed REAL, zoom TEXT, zoom_scale REAL, " +
                "tree TEXT, offered INTEGER NOT NULL DEFAULT 0)",
        )
    }

    /** By identity key or another of its names, else by URI for renamed files. */
    fun find(key: String, uri: String, sizeBytes: Long): Record? = match(key, uri, sizeBytes)?.record

    fun match(key: String, uri: String, sizeBytes: Long): Found? {
        val named = row(key) ?: alias(key)?.let(::row)
        // A bare address can be handed out again by another app, so it proves less than a name.
        if (named != null) return Found(named, byName = key.startsWith("f:"))
        return query("uri=?", uri).firstOrNull { ProgressKey.sameFile(it.sizeBytes, sizeBytes) }
            ?.let { Found(it, byName = false) }
    }

    fun row(key: String): Record? = query("key=?", key).firstOrNull()

    /** Settles which record a video belongs to now that its content is known, and remembers it. */
    fun identify(nameKey: String, uri: String, sizeBytes: Long, contentId: String?): Resolution {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val found = match(nameKey, uri, sizeBytes)
            val byContent = contentId?.let(::alias)
            val identity = IdentityRules.resolve(
                nameKey,
                contentId,
                found?.let {
                    IdentityRules.Match(it.record.key, it.record.playedAt, contentOf(it.record.key), it.byName)
                },
                byContent?.let { IdentityRules.Match(it, row(it)?.playedAt ?: -1, contentId, strong = false) },
            )
            identity.absorb?.let { merge(it, identity.key) }
            if (contentId != null) {
                db.delete("aliases", "key=? AND alias LIKE 'c:%'", arrayOf(identity.key))
                putAlias(contentId, identity.key)
            }
            if (nameKey != identity.key && nameKey.startsWith("f:") && row(nameKey) == null) {
                putAlias(nameKey, identity.key)
            }
            db.setTransactionSuccessful()
            return Resolution(identity.key, row(identity.key), identity.differentFile)
        } finally {
            db.endTransaction()
        }
    }

    /** Two records turned out to be one file: [to] survives with everything [from] knew. */
    private fun merge(from: String, to: String) {
        val old = row(from)
        val kept = row(to)
        if (old != null && kept != null) {
            save(
                kept.copy(
                    furthestMs = maxOf(kept.furthestMs, old.furthestMs),
                    watched = kept.watched || old.watched,
                    subtitleUri = kept.subtitleUri ?: old.subtitleUri,
                    subtitleShiftMs = if (kept.subtitleUri != null) kept.subtitleShiftMs else old.subtitleShiftMs,
                ),
            )
            delete(from)
        }
        val values = ContentValues().apply { put("key", to) }
        writableDatabase.update("bookmarks", values, "key=?", arrayOf(from))
        writableDatabase.update("aliases", values, "key=?", arrayOf(from))
        putAlias(from, to)
    }

    fun alias(alias: String): String? =
        readableDatabase.query("aliases", arrayOf("key"), "alias=?", arrayOf(alias), null, null, null)
            .use { if (it.moveToFirst()) it.getString(0) else null }

    /** Every further name of a record, for matching the library. */
    fun aliases(): Map<String, String> =
        readableDatabase.query("aliases", arrayOf("alias", "key"), null, null, null, null, null).use { c ->
            val result = HashMap<String, String>(c.count)
            while (c.moveToNext()) result[c.getString(0)] = c.getString(1)
            result
        }

    private fun contentOf(key: String): String? =
        readableDatabase.query("aliases", arrayOf("alias"), "key=? AND alias LIKE 'c:%'", arrayOf(key), null, null, null)
            .use { if (it.moveToFirst()) it.getString(0) else null }

    private fun putAlias(alias: String, key: String) {
        val values = ContentValues().apply {
            put("alias", alias)
            put("key", key)
        }
        writableDatabase.insertWithOnConflict("aliases", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    /** Records whose file has never been read, such as everything written by version 1.0. */
    fun withoutContent(): List<Record> =
        query("key NOT IN (SELECT key FROM aliases WHERE alias LIKE 'c:%')")

    /** Notes what an old record's file contains, without ever changing the record. */
    fun rememberContent(record: Record, contentId: String) {
        val size = ContentKey.sizeOf(contentId)
        if (!ProgressKey.sameFile(record.sizeBytes, size) || alias(contentId) != null) return
        putAlias(contentId, record.key)
    }

    fun folder(folderId: Long): FolderMemory =
        readableDatabase.query("folders", null, "folder=?", arrayOf(folderId.toString()), null, null, null).use { c ->
            if (!c.moveToFirst()) return FolderMemory()
            fun text(name: String) = c.getColumnIndexOrThrow(name).let { if (c.isNull(it)) null else c.getString(it) }
            fun number(name: String) = c.getColumnIndexOrThrow(name).let { if (c.isNull(it)) null else c.getLong(it) }
            fun real(name: String) = c.getColumnIndexOrThrow(name).let { if (c.isNull(it)) null else c.getFloat(it) }
            FolderMemory(
                audioLanguage = text("audio_lang"),
                audioLabel = text("audio_label"),
                subtitlesOn = number("subs_on")?.let { it != 0L },
                subtitleLanguage = text("sub_lang"),
                subtitleLabel = text("sub_label"),
                shiftMs = number("sub_shift"),
                speed = real("speed"),
                zoom = text("zoom")?.let { name -> ZoomMode.entries.firstOrNull { it.name == name } },
                zoomScale = real("zoom_scale") ?: 1f,
                tree = text("tree"),
                offered = number("offered") == 1L,
            )
        }

    fun saveFolder(folderId: Long, memory: FolderMemory) {
        val values = ContentValues().apply {
            put("folder", folderId)
            put("audio_lang", memory.audioLanguage)
            put("audio_label", memory.audioLabel)
            put("subs_on", memory.subtitlesOn?.let { if (it) 1 else 0 })
            put("sub_lang", memory.subtitleLanguage)
            put("sub_label", memory.subtitleLabel)
            put("sub_shift", memory.shiftMs)
            put("speed", memory.speed)
            put("zoom", memory.zoom?.name)
            put("zoom_scale", memory.zoomScale)
            put("tree", memory.tree)
            put("offered", if (memory.offered) 1 else 0)
        }
        writableDatabase.insertWithOnConflict("folders", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun all(): List<Record> = query(null)

    fun save(record: Record) {
        val values = ContentValues().apply {
            put("key", record.key)
            put("uri", record.uri)
            put("name", record.name)
            put("size", record.sizeBytes)
            put("duration", record.durationMs)
            put("position", record.positionMs)
            put("furthest", record.furthestMs)
            put("watched", if (record.watched) 1 else 0)
            put("played", record.playedAt)
            put("sub_uri", record.subtitleUri)
            put("sub_shift", record.subtitleShiftMs)
        }
        writableDatabase.insertWithOnConflict("progress", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun delete(key: String) {
        writableDatabase.delete("progress", "key=?", arrayOf(key))
    }

    private fun query(where: String?, vararg args: String): List<Record> =
        readableDatabase.query("progress", null, where, args, null, null, "played DESC").use { c ->
            val result = ArrayList<Record>(c.count)
            while (c.moveToNext()) result += read(c)
            result
        }

    private fun read(c: Cursor) = Record(
        key = c.getString(0),
        uri = c.getString(1),
        name = c.getString(2),
        sizeBytes = c.getLong(3),
        durationMs = c.getLong(4),
        positionMs = c.getLong(5),
        furthestMs = c.getLong(6),
        watched = c.getInt(7) != 0,
        playedAt = c.getLong(8),
        subtitleUri = if (c.isNull(9)) null else c.getString(9),
        subtitleShiftMs = c.getLong(10),
    )

    fun bookmarks(key: String): List<Bookmark> =
        readableDatabase.query("bookmarks", arrayOf("id", "position"), "key=?", arrayOf(key), null, null, "position")
            .use { c ->
                val result = ArrayList<Bookmark>(c.count)
                while (c.moveToNext()) result += Bookmark(c.getLong(0), c.getLong(1))
                result
            }

    fun addBookmark(key: String, positionMs: Long): Long {
        val values = ContentValues().apply {
            put("key", key)
            put("position", positionMs)
        }
        return writableDatabase.insert("bookmarks", null, values)
    }

    fun deleteBookmark(id: Long) {
        writableDatabase.delete("bookmarks", "id=?", arrayOf(id.toString()))
    }

    fun intro(folderId: Long): Intro? =
        readableDatabase.query(
            "intros", arrayOf("start_ms", "end_ms", "source"), "folder=?", arrayOf(folderId.toString()),
            null, null, null,
        ).use { c -> if (c.moveToFirst()) Intro(c.getLong(0), c.getLong(1), c.getString(2)) else null }

    fun saveIntro(folderId: Long, intro: Intro?) {
        if (intro == null) {
            writableDatabase.delete("intros", "folder=?", arrayOf(folderId.toString()))
            return
        }
        val values = ContentValues().apply {
            put("folder", folderId)
            put("start_ms", intro.startMs)
            put("end_ms", intro.endMs)
            put("source", intro.sourceKey)
        }
        writableDatabase.insertWithOnConflict("intros", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    private companion object {
        const val VERSION = 2
    }
}
