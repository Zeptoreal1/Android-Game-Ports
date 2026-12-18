package io.chatfusion.flutter.live

import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Cost of the per-frame work that decides whether a screenshot is sent, on the build machine's
 * JVM (not a phone; phone numbers come from liveStats() on the device). Printed to the test log.
 */
class LiveBenchmarkTest {
    @Test fun fingerprintAndCompareA720x1600Frame() {
        val w = 720; val h = 1600
        val a = IntArray(w * h) { (it * 2654435761L).toInt() or 0xFF000000.toInt() }
        val b = a.copyOf().also { it[800 * w + 300] = 0 }
        repeat(30) { Fingerprint.of(a, w, h) } // warm up
        val runs = 200
        val t0 = System.nanoTime()
        var prints: IntArray? = null
        repeat(runs) { prints = Fingerprint.of(if (it % 2 == 0) a else b, w, h) }
        val perFrameUs = (System.nanoTime() - t0) / runs / 1000
        val pa = Fingerprint.of(a, w, h)
        val t1 = System.nanoTime()
        repeat(10_000) { Fingerprint.same(pa, prints!!) }
        val compareNs = (System.nanoTime() - t1) / 10_000
        println("LIVE_BENCH fingerprint_us=$perFrameUs compare_ns=$compareNs cells=${pa.size}")
        assertTrue(perFrameUs < 50_000)
    }

    @Test fun bargeInDetectorPerFrame() {
        val frame = ByteArray(640) { (it * 31).toByte() }
        val d = BargeIn()
        repeat(2_000) { d.add(BargeIn.dbfs(frame)) }
        val t0 = System.nanoTime()
        repeat(50_000) { d.add(BargeIn.dbfs(frame)) }
        println("LIVE_BENCH bargein_ns_per_20ms_frame=${(System.nanoTime() - t0) / 50_000}")
    }
}
