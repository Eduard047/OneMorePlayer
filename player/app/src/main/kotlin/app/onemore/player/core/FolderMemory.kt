package app.onemore.player.core

/** What the user chose by hand for the videos of one folder; null means never chosen. */
data class FolderMemory(
    val audioLanguage: String? = null,
    val audioLabel: String? = null,
    val subtitlesOn: Boolean? = null,
    val subtitleLanguage: String? = null,
    val subtitleLabel: String? = null,
    val shiftMs: Long? = null,
    val speed: Float? = null,
    val zoom: ZoomMode? = null,
    val zoomScale: Float = 1f,
    /** The folder the user gave access to for finding subtitles. */
    val tree: String? = null,
    /** Access has been asked for once; it is not asked again. */
    val offered: Boolean = false,
)

/** Finds "the same" track in another episode: numbers differ between files, names rarely do. */
object TrackMatch {
    data class Candidate(val id: String, val language: String?, val label: String?, val supported: Boolean)

    fun best(tracks: List<Candidate>, language: String?, label: String?): String? {
        val usable = tracks.filter { it.supported }
        fun sameLabel(c: Candidate) = !label.isNullOrBlank() && c.label.equals(label, ignoreCase = true)
        fun sameLanguage(c: Candidate) = !language.isNullOrBlank() && c.language.equals(language, ignoreCase = true)
        return (
            usable.firstOrNull { sameLabel(it) && sameLanguage(it) }
                ?: usable.firstOrNull { sameLabel(it) }
                ?: usable.firstOrNull { sameLanguage(it) }
            )?.id
    }
}

/** Paths of folders relative to their storage volume, without leading or trailing slashes. */
object FolderPaths {
    fun normalize(path: String): String = path.trim('/')

    /** The folder of an absolute file path, null when it is not on a shared storage volume. */
    fun ofFile(path: String): String? {
        val match = Regex("^/(?:storage/emulated/\\d+|sdcard|storage/[^/]+)/(.*)$").find(path) ?: return null
        return match.groupValues[1].substringBeforeLast('/', "")
    }

    /** Android 11 and newer will not hand out the whole storage or the Download folder itself. */
    fun isRefused(path: String, sdk: Int): Boolean =
        sdk >= 30 && (path.isEmpty() || path.equals("Download", ignoreCase = true))

    /** True when access to [tree] includes [path]. */
    fun covers(tree: String, path: String): Boolean =
        tree.isEmpty() || path.equals(tree, ignoreCase = true) || path.startsWith("$tree/", ignoreCase = true)

    /** The same number MediaStore gives a folder (BUCKET_ID), for files opened by path. */
    fun bucketId(directory: String): Long = directory.lowercase().hashCode().toLong()
}

/** Which subtitle file belongs to a video. */
object SubtitleMatch {
    private val extensions = listOf("srt", "vtt")
    /** How people mark a language in a file name. For any other language its code has to do. */
    private val spellings = mapOf(
        "ru" to setOf("ru", "rus", "russian", "рус", "русский", "русские"),
        "en" to setOf("en", "eng", "english", "англ", "английские"),
        "uk" to setOf("uk", "ukr", "ua", "ukrainian", "укр", "українська", "українські", "украинские"),
    )
    private val names = spellings.values.flatten().toSet()
    private val known = names + setOf(
        "forced", "full", "sdh", "cc", "hi", "sub", "subs", "dub",
        "форс", "форсированные", "полные",
    )

    /** ISO 639 codes, two and three letters. Not "ii" (Sichuan Yi): it is the number of a sequel. */
    private val languages = (
        "aa ab ae af ak am an ar as av ay az ba be bg bh bi bm bn bo br bs ca ce ch co cr cs cu cv cy da de dv " +
            "dz ee el en eo es et eu fa ff fi fj fo fr fy ga gd gl gn gu gv ha he hi ho hr ht hu hy hz ia id ie " +
            "ig ik io is it iu ja jv ka kg ki kj kk kl km kn ko kr ks ku kv kw ky la lb lg li ln lo lt lu lv mg " +
            "mh mi mk ml mn mr ms mt my na nb nd ne ng nl nn no nr nv ny oc oj om or os pa pi pl ps pt qu rm rn " +
            "ro ru rw sa sc sd se sg si sk sl sm sn so sq sr ss st su sv sw ta te tg th ti tk tl tn to tr ts tt " +
            "tw ty ug uk ur uz ve vi vo wa wo xh yi yo za zh zu " +
            "alb ara arm aze baq bel ben bos bul bur cat ces chi cym cze dan deu dut ell eng epo est eus fas fil " +
            "fin fra fre geo ger glg gre heb hin hrv hun hye ice ind isl ita jpn kat kaz khm kir kor lat lav lit " +
            "mac mal mar may mkd mon msa mul mya nld nob nor pan per pol por ron rum rus slk slo slv spa sqi srp " +
            "swe tam tat tel tgk tha tur ukr und urd uzb vie wel zho"
        ).split(' ').toSet()

    /** What may follow a language code, as in "en-US" or "pt_BR". */
    private val regions = setOf("us", "gb", "br", "pt", "ru", "ua", "by", "kz", "cn", "tw", "hk", "mx", "es", "la", "ca", "fr", "de")

    private val romanNumber = Regex("[IVX]{2,}")

    /** Folders next to a video that hold its subtitles. */
    fun isSubtitleFolder(name: String): Boolean =
        name.lowercase() in setOf("subs", "sub", "subtitles", "субтитры")

    private class Ranked(val index: Int, val rank: List<Int>, val name: String)

    /**
     * Index of the best file for [video] among [files] (name, whether it lies in a subtitle
     * folder), or null. The name must be the video's, optionally followed by a language mark.
     * Subtitles in [language], a two-letter code, come first.
     */
    fun pick(video: String, files: List<Pair<String, Boolean>>, language: String = "ru"): Int? {
        val preferred = spellings[language] ?: setOf(language)
        val base = fold(video.substringBeforeLast('.', video))
        if (base.isEmpty()) return null
        val ranked = files.mapIndexedNotNull { index, (name, nested) ->
            val extension = name.substringAfterLast('.', "").lowercase()
            if (extension !in extensions) return@mapIndexedNotNull null
            val stem = fold(name.substringBeforeLast('.'))
            if (!stem.startsWith(base)) return@mapIndexedNotNull null
            val marks = marks(name.substringBeforeLast('.').substring(base.length)) ?: return@mapIndexedNotNull null
            val order = when {
                marks.any { it in preferred } -> 0
                marks.isEmpty() -> 1
                else -> 2
            }
            val forced = if (marks.any { it.startsWith("forced") || it.startsWith("форс") }) 1 else 0
            Ranked(
                index,
                listOf(forced, if (marks.isEmpty()) 0 else 1, order, if (nested) 1 else 0, extensions.indexOf(extension)),
                name,
            )
        }
        return ranked.minWithOrNull { a, b ->
            a.rank.indices.asSequence().map { a.rank[it].compareTo(b.rank[it]) }.firstOrNull { it != 0 }
                ?: a.name.compareTo(b.name)
        }?.index
    }

    /**
     * The words of a suffix such as ".rus.forced", null when it looks like part of another title:
     * every word has to be a language or a marker, and "II" or "VI" in capitals is a number.
     */
    private fun marks(suffix: String): List<String>? {
        if (suffix.isEmpty()) return emptyList()
        if (suffix[0] !in "._-[( ") return null
        val written = suffix.split('.', '_', '-', '[', ']', '(', ')', ' ').filter { it.isNotEmpty() }
        val words = written.map(::fold)
        var afterLanguage = false
        for ((index, word) in words.withIndex()) {
            if (romanNumber.matches(written[index])) return null
            val language = word in languages || word in names
            if (!language && word !in known && !(afterLanguage && word in regions)) return null
            afterLanguage = language
        }
        return words
    }

    private fun fold(text: String): String = buildString { for (c in text) append(NaturalOrder.fold(c)) }
}
