package com.bbflight.background_downloader

import java.io.EOFException
import java.io.InputStream

/** Binary uploads support a single explicit starting offset and an optional inclusive end. */
internal fun binaryUploadRange(headers: Map<String, String>, size: Long): LongRange? {
    if (size <= 0) return null
    val ranges = headers.filterKeys { it.equals("Range", ignoreCase = true) }.values
    if (ranges.isEmpty()) return 0L until size
    val value = ranges.singleOrNull() ?: return null
    val groups = Regex("""bytes=(\d+)-(\d*)""", RegexOption.IGNORE_CASE)
        .matchEntire(value.trim())?.groupValues ?: return null
    val start = groups[1].toLongOrNull() ?: return null
    val end = if (groups[2].isEmpty()) size - 1 else groups[2].toLongOrNull() ?: return null
    return if (start <= end && end < size) start..end else null
}

/** A content provider can skip fewer bytes than requested, including zero. */
internal fun InputStream.skipUploadPrefix(offset: Long) {
    var remaining = offset
    while (remaining > 0) {
        val skipped = skip(remaining)
        if (skipped < 0 || skipped > remaining) throw java.io.IOException("Invalid upload stream offset")
        if (skipped == 0L) {
            if (read() == -1) throw EOFException("Upload range starts after end of stream")
            remaining--
        } else {
            remaining -= skipped
        }
    }
}
