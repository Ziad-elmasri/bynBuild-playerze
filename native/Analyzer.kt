package com.ziadelmasri.playerze

import android.media.MediaCodec
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.sqrt

/** Measures how loud a song is, 100 ms at a time, at its beginning and its end, to find where to blend. */
object Analyzer {
    private const val WINDOW_MS = 100

    private const val FINE_MS = 25

    class Measure(val startMs: Long, val db: List<Double>, val fine: List<Double>)

    fun profile(path: String): Map<String, Any?> {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(path)
            var track = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if ((f.getString(MediaFormat.KEY_MIME) ?: "").startsWith("audio/")) {
                    track = i
                    format = f
                    break
                }
            }
            if (track < 0 || format == null || !format.containsKey(MediaFormat.KEY_DURATION)) {
                return mapOf("ok" to false)
            }
            val durationMs = format.getLong(MediaFormat.KEY_DURATION) / 1000
            if (durationMs < 20_000) return mapOf("ok" to false)
            extractor.selectTrack(track)
            val head = measure(extractor, format, 0, minOf(durationMs, 20_000L))
            val tail = measure(extractor, format, maxOf(0L, durationMs - 60_000L), durationMs)
            return mapOf(
                "ok" to (head.db.isNotEmpty() && tail.db.isNotEmpty()),
                "dur" to durationMs,
                "head" to head.db,
                "headStart" to head.startMs,
                "headFine" to head.fine,
                "tail" to tail.db,
                "tailStart" to tail.startMs,
                "tailFine" to tail.fine
            )
        } finally {
            extractor.release()
        }
    }

    private fun measure(extractor: MediaExtractor, format: MediaFormat, fromMs: Long, toMs: Long): Measure {
        val mime = format.getString(MediaFormat.KEY_MIME) ?: return Measure(0, emptyList(), emptyList())
        extractor.seekTo(fromMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        // Only the phone-independent software decoders: a vendor decoder running beside the player can bring the app down.
        val name = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .firstOrNull { !it.isEncoder && it.supportedTypes.any { t -> t.equals(mime, true) } &&
                (it.name.startsWith("OMX.google.") || it.name.startsWith("c2.android.")) }?.name
            ?: return Measure(0, emptyList(), emptyList())
        val codec = MediaCodec.createByCodecName(name)
        val levels = ArrayList<Double>()
        val fine = ArrayList<Double>()
        var firstPts = -1L
        try {
            codec.configure(format, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var rate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) format.getInteger(MediaFormat.KEY_SAMPLE_RATE) else 44100
            var channels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) else 2
            var sum = 0.0
            var frames = 0
            var sumFine = 0.0
            var framesFine = 0
            var inputDone = false
            var outputDone = false
            val deadline = System.nanoTime() + 8_000_000_000L
            while (!outputDone && System.nanoTime() < deadline) {
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(5_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)
                        val size = if (buffer == null) -1 else extractor.readSampleData(buffer, 0)
                        val time = extractor.sampleTime
                        if (size < 0 || time > toMs * 1000) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, time, 0)
                            extractor.advance()
                        }
                    }
                }
                val out = codec.dequeueOutputBuffer(info, 5_000)
                if (out >= 0) {
                    val buffer = codec.getOutputBuffer(out)
                    if (buffer != null && info.size > 0) {
                        if (firstPts < 0) firstPts = info.presentationTimeUs
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        val samples = buffer.order(ByteOrder.nativeOrder()).asShortBuffer()
                        val window = maxOf(1, rate * WINDOW_MS / 1000)
                        val windowFine = maxOf(1, rate * FINE_MS / 1000)
                        val count = maxOf(1, channels)
                        while (samples.remaining() >= count) {
                            var mono = 0.0
                            for (c in 0 until count) {
                                val v = samples.get().toDouble()
                                mono += v * v
                            }
                            sum += mono / count
                            sumFine += mono / count
                            frames++
                            framesFine++
                            if (framesFine >= windowFine) {
                                fine.add(20 * log10(maxOf(sqrt(sumFine / framesFine), 1.0) / 32768.0))
                                sumFine = 0.0
                                framesFine = 0
                            }
                            if (frames >= window) {
                                val rms = sqrt(sum / frames)
                                levels.add(20 * log10(maxOf(rms, 1.0) / 32768.0))
                                sum = 0.0
                                frames = 0
                            }
                        }
                    }
                    codec.releaseOutputBuffer(out, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                } else if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    if (f.containsKey(MediaFormat.KEY_SAMPLE_RATE)) rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (f.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                }
            }
        } finally {
            try {
                codec.stop()
            } catch (e: Exception) {
                // Already stopped.
            }
            codec.release()
        }
        return Measure(maxOf(0L, firstPts) / 1000, levels, fine)
    }
}
