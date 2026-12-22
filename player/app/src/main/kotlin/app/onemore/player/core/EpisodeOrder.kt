package app.onemore.player.core

/**
 * Recognises a series among the file names of a folder, so that "next" means the next episode
 * whatever order the library is sorted in. Names are episodes of one series when they differ only
 * in their episode number (and, after an explicit mark such as S01E02 or "3 серия", in titles).
 */
object EpisodeOrder {
    /** [series] groups names; [season], [episode] and [part] (the 1 of "2.1") order them. */
    data class Episode(val series: String, val season: Int, val episode: Int, val part: Int = 0)

    private val extension = Regex("""\.[\p{L}\p{N}]{1,5}$""")
    private val checksum = Regex("""[\[(][0-9a-f]{8}[\])]""")
    private const val WORD = "серия|сер|эпизод|эп|выпуск|часть|лекция|урок|занятие|глава|episode|ep|part|lesson|lecture|chapter|e"

    // "2.0" or "5.1" is a sound layout, unless it follows a word such as "лекция".
    private val noise = Regex(
        """(?<![\p{L}\p{N}])(\d{3,4}[pi]|[48]k|\d{3,4}[xх]\d{3,4}|[xh]\.?26[45]|hevc|10[- ]?bit|8[- ]?bit""" +
            """|(?<!(?<![\p{L}\p{N}])(?:$WORD)[ .№#_-]{0,3})[257]\.[01]|(19|20)\d\d)(?![\p{L}\p{N}])""",
    )
    private val date = Regex("""(?<!\d)((19|20)\d\d[-._]\d\d[-._]\d\d|\d\d[-._]\d\d[-._](19|20)\d\d)(?!\d)""")

    /**
     * Names that cameras, recorders and messengers give. A short prefix must not run into a longer
     * word ("Vida", "Movie"); a prefix that is an ordinary word must be followed by a number or by
     * what a recorder writes ("Record of Ragnarok" is a title).
     */
    private val camera = Regex(
        """^(?:(?:img|vid|mov|dsc|dscn|dscf|pxl|mvi|gopr|gh\d\d|gx\d\d|gp\d\d)(?!\p{L})""" +
            """|(?:dji|sam|cimg|hpim|mg|sdc)[ -]*\d{4}""" +
            """|screen[ -]?(?:record|shot|cast|capture)""" +
            """|(?:screen|record|recording|запись|запись экрана)[ -]*\d""" +
            """|(?:whatsapp|telegram)(?:[ -]*\d| (?:video|image|audio)(?!\p{L})))""",
    )

    private val seasonEpisode = Regex("""(?<![\p{L}\p{N}])s(\d{1,2})[ ._-]?e(\d{1,4})(?![\p{N}])""")
    private val cross = Regex("""(?<![\p{L}\p{N}])(\d{1,2})[xх](\d{2,3})(?![\p{L}\p{N}])""")
    private val seasonWord = Regex("""(?<![\p{L}\p{N}])(?:(\d{1,2}) ?(?:-?й )?сезон|(?:сезон|season) ?(\d{1,2}))(?![\p{L}\p{N}])""")
    private val wordFirst =
        Regex("""(?<![\p{L}\p{N}])($WORD)[ .№#_-]{0,3}(\d{1,4})(?:\.(\d{1,2}))?(?![\p{L}\p{N}])""")
    private val numberFirst = Regex("""(?<![\p{L}\p{N}])(\d{1,4}) ?(?:-?(?:я|ая|й) )?($WORD)(?![\p{L}\p{N}])""")

    /** "01. Title", "1) Title", "01 Title": a numbered list. "12 стульев" is not one. */
    private val leading = Regex("""^(?:(\d{1,3}) ?(?:[.)]|- )|(0\d{1,2}) )""")

    // Four digits count without a leading zero only: "0001" is a camera's counter.
    private val number = Regex("""(?<![\p{N}])([1-9]\d{3}|\d{1,3})(?![\p{N}])""")
    private val words = Regex("""\p{L}{2}""")

    /** Each way of reading a name as an episode. A plain number gives one candidate per number. */
    fun read(name: String): List<Episode> {
        var text = name.lowercase().replace('ё', 'е').replace(extension, "")
        val dated = date.containsMatchIn(text)
        text = text.replace(checksum, " ").replace('_', ' ')
        text = text.replace(date, " ").replace(noise, " ")
        var season = 0
        seasonWord.find(text)?.let {
            season = (it.groupValues[1].ifEmpty { it.groupValues[2] }).toInt()
            text = text.removeRange(it.range)
        }

        for (mark in listOf(seasonEpisode, cross)) {
            val match = mark.find(text) ?: continue
            return listOf(
                Episode(tidy(text.substring(0, match.range.first)), match.groupValues[1].toInt(), match.groupValues[2].toInt()),
            )
        }
        numberFirst.find(text)?.let {
            val prefix = tidy(text.substring(0, it.range.first))
            return listOf(Episode("$prefix#${it.groupValues[2]}", season, it.groupValues[1].toInt()))
        }
        wordFirst.find(text)?.let {
            val prefix = tidy(text.substring(0, it.range.first))
            val part = it.groupValues[3].toIntOrNull() ?: 0
            return listOf(Episode("$prefix#${it.groupValues[1]}", season, it.groupValues[2].toInt(), part))
        }
        // Camera and messenger files are numbered too, but they are not a series.
        if (dated || camera.containsMatchIn(text.trim())) return emptyList()
        leading.find(text.trim())?.let {
            val value = (it.groupValues[1].ifEmpty { it.groupValues[2] }).toInt()
            return listOf(Episode("#list", season, value))
        }
        return number.findAll(text).mapNotNull {
            val skeleton = text.substring(0, it.range.first) + "#" + text.substring(it.range.last + 1)
            // Without a title around it a four-digit number is just a file's number.
            if (it.value.length == 4 && !words.containsMatchIn(skeleton)) return@mapNotNull null
            Episode(tidy(skeleton), season, it.value.toInt())
        }.toList()
    }

    private fun tidy(text: String): String =
        text.replace(Regex("""[\s._\-–—\[\](){}]+"""), " ").trim()

    /**
     * The episodes of the series that [current] belongs to, in watching order; null when it is not
     * part of a series of at least two.
     */
    fun <T> series(items: List<T>, current: T, name: (T) -> String): List<T>? {
        val readings = items.map { read(name(it)) }
        val own = readings[items.indexOf(current).takeIf { it >= 0 } ?: return null]
        var best: List<Pair<T, Episode>> = emptyList()
        for (candidate in own) {
            val members = items.indices.mapNotNull { i ->
                val match = readings[i].firstOrNull {
                    it.series == candidate.series && (it.season == candidate.season || explicitSeasons(it, candidate))
                } ?: return@mapNotNull null
                items[i] to match
            }
            // With several numbers in a name, the one that actually varies is the episode.
            val different = distinct(members.map { it.second })
            if (different >= 2 && different > distinct(best.map { it.second })) {
                best = members
            }
        }
        if (best.isEmpty()) return null
        return best.sortedWith(
            compareBy<Pair<T, Episode>> { it.second.season }
                .thenBy { it.second.episode }
                .thenBy { it.second.part }
                .then { a, b -> NaturalOrder.compare(name(a.first), name(b.first)) },
        ).map { it.first }
    }

    private fun explicitSeasons(a: Episode, b: Episode) = a.season > 0 && b.season > 0

    private fun distinct(episodes: List<Episode>) =
        episodes.map { Triple(it.season, it.episode, it.part) }.distinct().size
}
