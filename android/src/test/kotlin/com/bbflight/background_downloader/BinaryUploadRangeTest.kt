package com.bbflight.background_downloader

import java.io.ByteArrayInputStream
import java.io.EOFException
import org.junit.Test

class BinaryUploadRangeTest {
    @Test
    fun rangeIncludesTheLastByte() {
        check(binaryUploadRange(emptyMap(), 10) == 0L..9L)
        check(binaryUploadRange(mapOf("range" to "bytes=2-4"), 10) == 2L..4L)
        check(binaryUploadRange(mapOf("Range" to "bytes=9-"), 10) == 9L..9L)
    }

    @Test
    fun invalidRangesFailClosed() {
        for (value in listOf("bytes=4-2", "bytes=3-10", "bytes=10-", "bytes=-", "bytes=1-2,3-4",
                "bytes=2-9999999999999999999999999", "prefix bytes=2-3")) {
            check(binaryUploadRange(mapOf("Range" to value), 10) == null)
        }
        check(binaryUploadRange(mapOf("Range" to "bytes=1-", "range" to "bytes=2-"), 10) == null)
        check(binaryUploadRange(emptyMap(), 0) == null)
    }

    @Test
    fun handlesShortAndNonSeekableStreams() {
        for (step in 0L..2L) {
            val stream = object : ByteArrayInputStream(ByteArray(10) { it.toByte() }) {
                override fun skip(n: Long): Long = super.skip(minOf(n, step))
            }
            stream.skipUploadPrefix(7)
            check(stream.read() == 7)
            check(runCatching { stream.skipUploadPrefix(5) }.exceptionOrNull() is EOFException)
        }
    }
}
