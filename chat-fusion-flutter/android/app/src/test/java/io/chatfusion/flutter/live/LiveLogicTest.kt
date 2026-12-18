package io.chatfusion.flutter.live

import android.text.InputType.*
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

/** Chat Fusion's own Live Assist logic: capture dedupe, barge-in detection, secret fields. */
class LiveLogicTest {
    private fun pcm(amplitude: Double, ms: Int, rate: Int = 16_000): ByteArray {
        val n = rate * ms / 1000
        val out = ByteArray(n * 2)
        for (i in 0 until n) {
            val v = (amplitude * 32767 * sin(2 * PI * 440 * i / rate)).toInt()
            out[2 * i] = (v and 255).toByte(); out[2 * i + 1] = (v shr 8).toByte()
        }
        return out
    }

    @Test fun identicalFramesAreDuplicates() {
        val a = IntArray(24 * 50) { (it * 7) % 256 }
        assertTrue(Fingerprint.same(a, a.copyOf()))
    }

    @Test fun noiseBelowTheThresholdIsStillTheSameScreen() {
        val a = IntArray(24 * 50) { 128 }
        val b = a.copyOf().also { it[10] += Fingerprint.THRESHOLD; it[600] -= Fingerprint.THRESHOLD }
        assertTrue(Fingerprint.same(a, b))
    }

    @Test fun oneChangedCellIsANewScreen() {
        // A cell is about 30 x 30 px of a 720 px frame: a new toast, badge or typed word.
        val a = IntArray(24 * 50) { 128 }
        val b = a.copyOf().also { it[500] += Fingerprint.THRESHOLD + 1 }
        assertFalse(Fingerprint.same(a, b))
    }

    @Test fun firstFrameAndRotationAreNeverDuplicates() {
        val a = IntArray(24 * 50)
        assertFalse(Fingerprint.same(null, a))
        assertFalse(Fingerprint.same(IntArray(24 * 30), a))
    }

    private fun screen(w: Int = 720, h: Int = 1600) = IntArray(w * h) { 0xFFF0F0F0.toInt() }
    private fun draw(px: IntArray, x0: Int, y0: Int, w: Int, h: Int, width: Int = 720) {
        for (y in y0 until y0 + h) for (x in x0 until x0 + w) px[y * width + x] = 0xFF202020.toInt()
    }

    @Test fun gridIsTwentyFourSquareCells() {
        assertEquals(24 * 54, Fingerprint.of(screen(), 720, 1600).size) // 1600 / 30, rounded up
    }

    @Test fun oneTypedLetterChangesTheFingerprint() {
        val before = Fingerprint.of(screen(), 720, 1600)
        val px = screen().also { draw(it, 301, 811, 9, 14) } // a 9 x 14 px glyph
        assertFalse(Fingerprint.same(before, Fingerprint.of(px, 720, 1600)))
    }

    @Test fun anIdenticalRedrawIsADuplicate() {
        val a = screen().also { draw(it, 40, 200, 300, 60) }
        val b = screen().also { draw(it, 40, 200, 300, 60) }
        assertTrue(Fingerprint.same(Fingerprint.of(a, 720, 1600), Fingerprint.of(b, 720, 1600)))
    }

    @Test fun levelOfSilenceAndFullScale() {
        assertTrue(BargeIn.dbfs(ByteArray(640)) < -100)
        assertEquals(-3.0, BargeIn.dbfs(pcm(1.0, 20)), 0.2) // a full-scale sine is -3 dBFS
        assertEquals(-26.0, BargeIn.dbfs(pcm(0.0708, 20)), 0.3)
    }

    @Test fun echoAtTheBaselineNeverInterrupts() {
        val d = BargeIn()
        repeat(200) { assertFalse(d.add(-38.0)) } // four seconds of residual echo
    }

    @Test fun sustainedSpeechInterruptsWithin300ms() {
        val d = BargeIn()
        repeat(20) { d.add(-50.0) } // 400 ms baseline
        val frames = (1..30).indexOfFirst { d.add(-25.0) } + 1
        assertEquals(15, frames) // 15 frames of 20 ms
    }

    @Test fun shortClicksDoNotInterrupt() {
        val d = BargeIn()
        repeat(20) { d.add(-50.0) }
        repeat(50) { i -> assertFalse(d.add(if (i % 4 == 0) -20.0 else -50.0)) }
    }

    @Test fun quietSpeechBelowTheFloorDoesNotInterrupt() {
        val d = BargeIn()
        repeat(20) { d.add(-80.0) }
        repeat(50) { assertFalse(d.add(-45.0)) } // above baseline + 12 but under -42 dBFS
    }

    @Test fun passwordAndPinFieldsAreSensitive() {
        for (v in listOf(TYPE_TEXT_VARIATION_PASSWORD, TYPE_TEXT_VARIATION_VISIBLE_PASSWORD, TYPE_TEXT_VARIATION_WEB_PASSWORD))
            assertTrue(LiveEditor.sensitive(TYPE_CLASS_TEXT or v))
        assertTrue(LiveEditor.sensitive(TYPE_CLASS_NUMBER or TYPE_NUMBER_VARIATION_PASSWORD))
        assertFalse(LiveEditor.sensitive(TYPE_CLASS_TEXT or TYPE_TEXT_VARIATION_EMAIL_ADDRESS))
        assertFalse(LiveEditor.sensitive(TYPE_CLASS_TEXT or TYPE_TEXT_FLAG_MULTI_LINE))
        assertFalse(LiveEditor.sensitive(TYPE_CLASS_NUMBER))
    }
}
