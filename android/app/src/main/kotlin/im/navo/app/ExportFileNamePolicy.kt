package im.navo.app

/** Names are already sanitized and UTF-8 bounded by the shared Dart resolver. */
internal object ExportFileNamePolicy {
    fun availableName(requested: String, existing: Set<String>): String {
        if (requested !in existing) return requested
        val compound = Regex("\\.tar\\.(gz|bz2|xz|zst)$", RegexOption.IGNORE_CASE).find(requested)
        val dot = compound?.range?.first
            ?: requested.lastIndexOf('.').takeIf { it > 0 }
            ?: requested.length
        val stem = requested.substring(0, dot)
        val suffix = requested.substring(dot)
        var index = 1
        var candidate: String
        do { candidate = "$stem (${index++})$suffix" } while (candidate in existing)
        return candidate
    }
}
