package app.onemore.player.core

/** Just enough JSON for the acceptance cases; org.json is only a stub in plain Android unit tests. */
object Json {
    fun parse(text: String): Any? {
        val reader = Reader(text)
        val value = reader.value()
        reader.space()
        require(reader.done) { "trailing text" }
        return value
    }

    private class Reader(val text: String) {
        var at = 0
        val done get() = at >= text.length

        fun space() {
            while (at < text.length && text[at].isWhitespace()) at++
        }

        private fun take(c: Char) {
            space()
            require(text[at] == c) { "expected $c at $at" }
            at++
        }

        private fun next(c: Char): Boolean {
            space()
            if (text[at] != c) return false
            at++
            return true
        }

        fun value(): Any? {
            space()
            return when (text[at]) {
                '{' -> obj()
                '[' -> array()
                '"' -> string()
                't' -> word("true", true)
                'f' -> word("false", false)
                'n' -> word("null", null)
                else -> number()
            }
        }

        private fun obj(): Map<String, Any?> {
            val result = LinkedHashMap<String, Any?>()
            take('{')
            if (next('}')) return result
            do {
                space()
                val key = string()
                take(':')
                result[key] = value()
            } while (next(','))
            take('}')
            return result
        }

        private fun array(): List<Any?> {
            val result = ArrayList<Any?>()
            take('[')
            if (next(']')) return result
            do result.add(value()) while (next(','))
            take(']')
            return result
        }

        private fun string(): String {
            take('"')
            val out = StringBuilder()
            while (text[at] != '"') {
                var c = text[at++]
                if (c == '\\') {
                    c = when (val escaped = text[at++]) {
                        'n' -> '\n'
                        't' -> '\t'
                        'r' -> '\r'
                        'b' -> '\b'
                        'f' -> '\u000C'
                        'u' -> text.substring(at, at + 4).toInt(16).toChar().also { at += 4 }
                        else -> escaped
                    }
                }
                out.append(c)
            }
            at++
            return out.toString()
        }

        private fun number(): Double {
            val start = at
            while (at < text.length && text[at] in "+-.eE0123456789") at++
            return text.substring(start, at).toDouble()
        }

        private fun <T> word(expected: String, result: T): T {
            require(text.startsWith(expected, at)) { "unexpected text at $at" }
            at += expected.length
            return result
        }
    }
}
