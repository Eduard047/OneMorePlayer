package app.onemore.player.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import app.onemore.player.core.FolderPaths
import app.onemore.player.core.SubtitleMatch

/** A file seen in a folder the user gave access to. */
data class FolderFile(val name: String, val uri: String, val inSubtitleFolder: Boolean)

/** Folders the user let the app read, for finding subtitles. Blocking. */
interface SubtitleFolders {
    /** The granted folder to search for videos lying at [path], null when there is none. */
    fun access(chosen: String?, path: String?): String?

    fun list(tree: String, path: String?): List<FolderFile>

    /** Keeps the access for the next launches. */
    fun persist(tree: String)
}

class SafSubtitleFolders(private val context: Context) : SubtitleFolders {
    private val resolver get() = context.contentResolver

    override fun access(chosen: String?, path: String?): String? = try {
        val granted = resolver.persistedUriPermissions.filter { it.isReadPermission }.map { it.uri }
        val same = granted.firstOrNull { it.toString() == chosen }
        val covering = granted.firstOrNull { uri ->
            path != null && treePath(uri)?.let { FolderPaths.covers(it, path) } == true
        }
        (same ?: covering)?.toString()
    } catch (e: Exception) {
        null
    }

    override fun list(tree: String, path: String?): List<FolderFile> {
        val root = Uri.parse(tree)
        return try {
            val rootId = DocumentsContract.getTreeDocumentId(root)
            val rootPath = treePath(root)
            // In shared storage document ids are paths, so the video's folder can be addressed.
            val folder = if (path != null && rootPath != null && FolderPaths.covers(rootPath, path)) {
                rootId.substringBefore(':') + ":" + path
            } else {
                rootId
            }
            val result = ArrayList<FolderFile>()
            val nested = ArrayList<String>()
            children(root, folder) { id, name, directory ->
                if (!directory) {
                    result += file(root, id, name, false)
                } else if (SubtitleMatch.isSubtitleFolder(name)) {
                    nested += id
                }
            }
            for (inner in nested) {
                children(root, inner) { id, name, directory -> if (!directory) result += file(root, id, name, true) }
            }
            result
        } catch (e: Exception) {
            // Access was withdrawn or the provider failed.
            emptyList()
        }
    }

    override fun persist(tree: String) {
        runCatching { resolver.takePersistableUriPermission(Uri.parse(tree), Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    }

    private fun file(tree: Uri, id: String, name: String, nested: Boolean) =
        FolderFile(name, DocumentsContract.buildDocumentUriUsingTree(tree, id).toString(), nested)

    private fun treePath(tree: Uri): String? {
        if (tree.authority != EXTERNAL_STORAGE) return null
        val id = runCatching { DocumentsContract.getTreeDocumentId(tree) }.getOrNull() ?: return null
        return FolderPaths.normalize(id.substringAfter(':', ""))
    }

    private fun children(tree: Uri, id: String, each: (String, String, Boolean) -> Unit) {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        resolver.query(uri, columns, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val name = c.getString(1) ?: continue
                each(c.getString(0), name, c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR)
            }
        }
    }

    companion object {
        const val EXTERNAL_STORAGE = "com.android.externalstorage.documents"

        /** Where the folder picker should start. */
        fun initialUri(path: String): Uri = DocumentsContract.buildDocumentUri(EXTERNAL_STORAGE, "primary:$path")
    }
}
