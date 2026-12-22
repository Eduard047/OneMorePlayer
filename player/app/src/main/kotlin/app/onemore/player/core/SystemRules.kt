package app.onemore.player.core

enum class Access { FULL, PARTIAL, NONE }

/** Which videos the app may see, depending on the Android version and granted permissions. */
fun videoAccess(sdk: Int, readVideo: Boolean, userSelected: Boolean, readStorage: Boolean): Access = when {
    sdk >= 34 && readVideo -> Access.FULL
    sdk >= 34 && userSelected -> Access.PARTIAL
    sdk >= 33 -> if (readVideo) Access.FULL else Access.NONE
    else -> if (readStorage) Access.FULL else Access.NONE
}

/**
 * The system answers a permission request without showing its dialog. No reason to explain is offered
 * then, neither before nor after asking; a dialog that was dismissed the first time looks the same,
 * hence the refusal that has to have come earlier.
 */
fun permissionDialogBlocked(refusedBefore: Boolean, rationaleBefore: Boolean, rationaleAfter: Boolean) =
    refusedBefore && !rationaleBefore && !rationaleAfter

enum class ErrorKind {
    FILE_NOT_FOUND,
    NO_PERMISSION,
    IO,
    UNSUPPORTED_CONTAINER,
    DAMAGED,
    VIDEO_DECODER,
    AUDIO_DECODER,
    DECODER,
    AUDIO_OUTPUT,
    UNKNOWN,
}

/** Short codec names people recognise, from a MIME type. */
fun codecName(mime: String?): String {
    val m = mime?.lowercase() ?: return ""
    return when {
        m.contains("dts.hd") || m.contains("dts.uhd") -> "DTS-HD"
        m.contains("dts") -> "DTS"
        m.endsWith("true-hd") -> "Dolby TrueHD"
        m.endsWith("eac3") || m.endsWith("eac3-joc") -> "Dolby Digital Plus"
        m.endsWith("ac3") -> "Dolby Digital"
        m.endsWith("ac4") -> "Dolby AC-4"
        m == "audio/mp4a-latm" -> "AAC"
        m == "audio/mpeg" -> "MP3"
        m == "video/avc" -> "H.264"
        m == "video/hevc" -> "H.265"
        m == "video/av01" -> "AV1"
        m == "video/x-vnd.on2.vp9" -> "VP9"
        m == "video/mp4v-es" -> "MPEG-4"
        m == "video/mpeg2" -> "MPEG-2"
        m == "video/dolby-vision" -> "Dolby Vision"
        m == "video/wvc1" -> "VC-1"
        else -> m.substringAfter('/').removePrefix("x-").removePrefix("vnd.").uppercase()
    }
}
