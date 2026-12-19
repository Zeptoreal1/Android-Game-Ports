package io.chatfusion.flutter.live

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * Continuous conversation for Live Assist.
 *
 * Listening never needs a button: Android's speech recogniser is restarted after every result,
 * silence or error while the session runs and the microphone is not muted. Replies are spoken
 * with text-to-speech. While a reply plays, recognition pauses and an echo-cancelled
 * microphone stream (VOICE_COMMUNICATION) watches for the person starting to talk; sustained
 * speech above the level measured at the start of the reply stops playback at once (barge-in)
 * and listening resumes. That stream also feeds Joyride's VoiceSpectrum, so the bars show real
 * speech bands; while the recogniser listens, they follow its reported level instead.
 */
internal class LiveVoice(private val context: Context, private val events: Events) : AutoCloseable {
    interface Events {
        fun heard(text: String, final: Boolean)
        fun speaking(on: Boolean)
        fun interrupted()
        fun level(bands: DoubleArray)
        fun state(text: String)
    }

    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private val queued = mutableListOf<String>()
    private var listening = false
    private var closed = false
    var muted = false
        private set
    @Volatile private var speakingNow = false
    @Volatile private var bargeThread: Thread? = null
    private var restartDelay = 40L

    val available get() = SpeechRecognizer.isRecognitionAvailable(context) &&
        context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun start() {
        tts = TextToSpeech(context) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                tts?.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(id: String) { main.post { onSpeakStart() } }
                    override fun onDone(id: String) { main.post { if (tts?.isSpeaking != true) onSpeakEnd() } }
                    @Deprecated("Deprecated in Java") override fun onError(id: String) { main.post { onSpeakEnd() } }
                    override fun onStop(id: String, interrupted: Boolean) { main.post { onSpeakEnd() } }
                })
                queued.forEach { speak(it) }
                queued.clear()
            }
        }
        if (available) listen()
    }

    fun setMuted(on: Boolean) {
        muted = on
        if (on) {
            stopListening()
            stopBargeIn()
            events.level(DoubleArray(VoiceSpectrum.BANDS))
            events.state("Microphone off")
        } else if (!speakingNow) listen()
    }

    /** Speaks [text]; anything already playing is replaced. */
    fun speak(text: String) {
        val t = text.trim()
        if (t.isEmpty() || closed) return
        if (!ttsReady) { queued.add(t); return }
        tts?.speak(t.take(TextToSpeech.getMaxSpeechInputLength() - 1), TextToSpeech.QUEUE_FLUSH, null, "live-" + System.nanoTime())
    }

    fun stopSpeaking() {
        queued.clear()
        tts?.stop()
        onSpeakEnd()
    }

    private fun onSpeakStart() {
        if (speakingNow || closed) return
        speakingNow = true
        events.speaking(true)
        events.state("Speaking")
        stopListening()
        if (!muted) startBargeIn()
    }

    private fun onSpeakEnd() {
        if (!speakingNow) return
        speakingNow = false
        stopBargeIn()
        events.speaking(false)
        // Listen again at once: the person usually starts talking the moment the reply ends
        // (or is already talking, when they interrupted it).
        if (!muted && !closed) main.postDelayed({ if (!speakingNow) listen() }, 30)
    }

    // ---- recognition ---------------------------------------------------------------------

    private fun listen() {
        if (closed || muted || speakingNow || listening || !available) return
        val r = recognizer ?: SpeechRecognizer.createSpeechRecognizer(context).also { recognizer = it; it.setRecognitionListener(listener) }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale.getDefault().toLanguageTag())
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 900L)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 700L)
        listening = true
        try { r.startListening(intent); events.state("Listening") } catch (e: Exception) { listening = false; retry() }
    }

    private fun stopListening() {
        if (!listening) return
        listening = false
        runCatching { recognizer?.cancel() }
    }

    private fun retry() {
        if (closed || muted || speakingNow) return
        main.postDelayed({ listen() }, restartDelay)
        restartDelay = (restartDelay * 2).coerceAtMost(3_000L)
    }

    private val listener = object : RecognitionListener {
        override fun onReadyForSpeech(p: Bundle?) { restartDelay = 40L; events.state("Listening") }
        override fun onBeginningOfSpeech() { events.state("Hearing you") }
        override fun onRmsChanged(db: Float) {
            // The recogniser reports one level (about -2 to 10 dB); spread it over the bars.
            val v = ((db + 2f) / 12f).coerceIn(0f, 1f).toDouble()
            events.level(doubleArrayOf(v * .55, v * .85, v, v * .8, v * .5))
        }
        override fun onBufferReceived(b: ByteArray?) {}
        override fun onEndOfSpeech() { events.state("Got it") }
        override fun onError(error: Int) {
            listening = false
            events.level(DoubleArray(VoiceSpectrum.BANDS))
            if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) { events.state("Microphone not allowed"); return }
            if (error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY) runCatching { recognizer?.destroy() }.also { recognizer = null }
            // No match / silence are normal in a continuous session: listen again.
            if (error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) restartDelay = 40L
            // The recogniser can wedge (client/server errors): make a fresh one.
            if (error == SpeechRecognizer.ERROR_CLIENT || error == SpeechRecognizer.ERROR_SERVER || error == 11 /* SERVER_DISCONNECTED */) {
                runCatching { recognizer?.destroy() }; recognizer = null
            }
            retry()
        }
        override fun onPartialResults(b: Bundle?) {
            val t = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            if (t.isNotBlank()) events.heard(t, false)
        }
        override fun onResults(b: Bundle?) {
            listening = false
            events.level(DoubleArray(VoiceSpectrum.BANDS))
            val t = b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            if (t.isNotBlank()) events.heard(t, true)
            restartDelay = 40L
            retry()
        }
        override fun onEvent(type: Int, p: Bundle?) {}
    }

    // ---- barge-in while speaking -----------------------------------------------------------

    @SuppressLint("MissingPermission")
    private fun startBargeIn() {
        if (bargeThread != null || context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) return
        val thread = Thread({
            val rate = 16_000
            val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            val rec = try {
                AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, rate, AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT, maxOf(min, rate / 5))
            } catch (e: Exception) { return@Thread }
            if (rec.state != AudioRecord.STATE_INITIALIZED) { rec.release(); return@Thread }
            val aec = if (AcousticEchoCanceler.isAvailable()) runCatching { AcousticEchoCanceler.create(rec.audioSessionId)?.apply { enabled = true } }.getOrNull() else null
            val ns = if (NoiseSuppressor.isAvailable()) runCatching { NoiseSuppressor.create(rec.audioSessionId)?.apply { enabled = true } }.getOrNull() else null
            val spectrum = VoiceSpectrum(rate)
            val detector = BargeIn()
            val buf = ByteArray(rate / 50 * 2) // 20 ms
            try {
                rec.startRecording()
                while (bargeThread === Thread.currentThread() && speakingNow) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n <= 0) continue
                    val pcm = if (n == buf.size) buf else buf.copyOf(n)
                    spectrum.add(pcm)?.let { bands -> main.post { events.level(bands) } }
                    if (detector.add(BargeIn.dbfs(pcm))) {
                        main.post {
                            if (!speakingNow) return@post
                            tts?.stop()
                            events.interrupted()
                            onSpeakEnd()
                        }
                        break
                    }
                }
            } catch (_: Exception) {
            } finally {
                runCatching { rec.stop() }
                aec?.release(); ns?.release()
                rec.release()
            }
        }, "live-barge-in")
        bargeThread = thread
        thread.start()
    }

    private fun stopBargeIn() { bargeThread = null }

    override fun close() {
        closed = true
        stopBargeIn()
        stopListening()
        runCatching { recognizer?.destroy() }
        recognizer = null
        tts?.stop()
        tts?.shutdown()
        tts = null
    }
}

/**
 * Decides when the person talks over a reply. The first 400 ms of playback set the baseline
 * (what is left of the reply after echo cancellation); speech must then stay 12 dB above that
 * baseline, and above -42 dBFS, for 300 ms.
 */
internal class BargeIn(private val frameMs: Int = 20) {
    private var frames = 0
    private var baseline = -90.0
    private var baselineSum = 0.0
    private var loud = 0

    fun add(db: Double): Boolean {
        frames++
        if (frames * frameMs <= 400) {
            baselineSum += db
            baseline = baselineSum / frames
            return false
        }
        if (db > -42.0 && db > baseline + 12.0) loud++ else loud = maxOf(0, loud - 1)
        return loud * frameMs >= 300
    }

    companion object {
        /** Level of little-endian PCM16 in dB relative to full scale. */
        fun dbfs(pcm: ByteArray): Double {
            var sum = 0.0
            var n = 0
            var i = 0
            while (i + 1 < pcm.size) {
                val s = ((pcm[i].toInt() and 255) or (pcm[i + 1].toInt() shl 8)).toShort() / 32768.0
                sum += s * s
                n++
                i += 2
            }
            if (n == 0) return -120.0
            return 20 * log10(sqrt(sum / n) + 1e-9)
        }
    }
}
