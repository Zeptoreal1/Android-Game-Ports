package io.chatfusion.flutter

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** Plain-JVM checks of the audit fixes that need no device: TTS chunking and cache eviction. */
class NativeLogicTest {
    @Test fun longSpeechIsSplitWithoutLosingText() {
        val text = (1..400).joinToString(" ") { "Sentence number $it is here." }
        val parts = NativeUtil.chunks(text, 3800)
        assertTrue(parts.size > 1)
        assertTrue(parts.all { it.length <= 3800 })
        assertEquals(text.replace(" ", ""), parts.joinToString("").replace(" ", ""))
        // Pieces end at sentence ends where possible.
        assertTrue(parts.dropLast(1).all { it.endsWith(".") })
    }

    @Test fun shortSpeechIsOnePiece() {
        assertEquals(listOf("Hello there."), NativeUtil.chunks("  Hello there.  ", 3800))
        assertTrue(NativeUtil.chunks("   ", 3800).isEmpty())
    }

    @Test fun screenshotEvictionKeepsNewestAndRecent() {
        val dir = Files.createTempDirectory("shots").toFile()
        val now = System.currentTimeMillis()
        // 50 old shots and 5 from the last minute.
        for (i in 0 until 50) File(dir, "shot-$i.jpg").apply { writeText("x"); setLastModified(now - 3_600_000L - i * 1000L) }
        for (i in 0 until 5) File(dir, "new-$i.jpg").apply { writeText("x"); setLastModified(now - i * 1000L) }
        NativeUtil.evictShots(dir)
        val left = dir.listFiles()!!
        assertEquals(40, left.size)
        assertTrue((0 until 5).all { File(dir, "new-$it.jpg").exists() })
        dir.deleteRecursively()
    }

    @Test fun attachmentEvictionDropsStaleFilesOnly() {
        val dir = Files.createTempDirectory("attach").toFile()
        val now = System.currentTimeMillis()
        val old = File(dir, "file-1-0.bin").apply { writeText("x"); setLastModified(now - 25 * 3_600_000L) }
        val fresh = File(dir, "file-2-0.bin").apply { writeText("x"); setLastModified(now) }
        NativeUtil.evictAttachments(dir)
        assertTrue(!old.exists())
        assertTrue(fresh.exists())
        dir.deleteRecursively()
    }

    @Test fun cursorGlideIsVisibleButNotSlow() {
        assertEquals(0L, TapCursor.travelMs(2.0, 3f)) // already there: no wait (double taps)
        assertEquals(280L, TapCursor.travelMs(60.0, 3f)) // short trips still take long enough to see
        assertEquals(750L, TapCursor.travelMs(5000.0, 3f)) // long trips are capped
    }
}
