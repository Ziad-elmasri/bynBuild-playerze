package com.ziadelmasri.playerze

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteOrder

/** Turns the sound of any video or audio file into MP3 with the LAME encoder (decode, then encode). */
object Mp3 {
    private fun clean(name: String) = name.replace(Regex("[\\\\/:*?\"<>|]"), "_").trim().ifEmpty { "file" }

    // The wrapper is reached by name so that a different package in the library cannot stop the build.
    private val packages = listOf("com.naman14.androidlame", "com.northerncaptain.androidlame", "com.naman14.androidlame.lame")

    private class Lame(rate: Int, channels: Int, kbps: Int) {
        private val encoder: Any
        private val encodeMethod: java.lang.reflect.Method
        private val flushMethod: java.lang.reflect.Method

        init {
            var found: Pair<Class<*>, Class<*>>? = null
            for (p in packages) {
                try {
                    found = Pair(Class.forName("$p.LameBuilder"), Class.forName("$p.AndroidLame"))
                    break
                } catch (e: ClassNotFoundException) {
                    // Try the next name.
                }
            }
            val (builderClass, lameClass) = found ?: throw IllegalStateException("MP3 encoder is missing")
            var b = builderClass.getDeclaredConstructor().newInstance()
            b = builderClass.getMethod("setInSampleRate", Int::class.javaPrimitiveType).invoke(b, rate)
            b = builderClass.getMethod("setOutChannels", Int::class.javaPrimitiveType).invoke(b, channels)
            b = builderClass.getMethod("setOutBitrate", Int::class.javaPrimitiveType).invoke(b, kbps)
            b = builderClass.getMethod("setOutSampleRate", Int::class.javaPrimitiveType).invoke(b, rate)
            encoder = builderClass.getMethod("build").invoke(b)!!
            encodeMethod = lameClass.getMethod(
                "encode", ShortArray::class.java, ShortArray::class.java, Int::class.javaPrimitiveType, ByteArray::class.java
            )
            flushMethod = lameClass.getMethod("lameFlush", ByteArray::class.java)
        }

        fun encode(left: ShortArray, right: ShortArray, samples: Int, out: ByteArray): Int =
            (encodeMethod.invoke(encoder, left, right, samples, out) as Number).toInt()

        fun flush(out: ByteArray): Int = (flushMethod.invoke(encoder, out) as Number).toInt()
    }

    fun convert(context: Context, path: String, name: String, kbps: Int): String {
        val extractor = MediaExtractor()
        if (path.startsWith("content:")) extractor.setDataSource(context, Uri.parse(path), null) else extractor.setDataSource(path)
        val temp = File(context.cacheDir, "mp3_${System.nanoTime()}.mp3")
        var codec: MediaCodec? = null
        try {
            val index = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IllegalStateException("No sound in this file")
            extractor.selectTrack(index)
            val format = extractor.getTrackFormat(index)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()

            val out = FileOutputStream(temp).buffered(1 shl 16)
            var lame: Lame? = null
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var left = ShortArray(0)
            var right = ShortArray(0)
            var mp3 = ByteArray(0)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false

            while (!outputDone) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (o >= 0) {
                    if (info.size > 0) {
                        val f = codec.outputFormat
                        val rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if (lame == null) lame = Lame(rate, if (channels >= 2) 2 else 1, kbps)
                        val shorts = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                        val total = info.size / 2
                        val frames = total / channels
                        if (left.size < frames) {
                            left = ShortArray(frames)
                            right = ShortArray(frames)
                            mp3 = ByteArray((frames * 1.25 + 7200).toInt())
                        }
                        val all = ShortArray(total)
                        shorts.get(all)
                        for (n in 0 until frames) {
                            left[n] = all[n * channels]
                            right[n] = if (channels >= 2) all[n * channels + 1] else all[n * channels]
                        }
                        val bytes = lame!!.encode(left, right, frames, mp3)
                        if (bytes > 0) out.write(mp3, 0, bytes)
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                }
            }
            if (lame != null) {
                val tail = ByteArray(7200)
                val bytes = lame.flush(tail)
                if (bytes > 0) out.write(tail, 0, bytes)
            }
            out.close()
            if (lame == null) throw IllegalStateException("No sound decoded")
            Tools.put(context, temp, clean(name) + ".mp3", "audio/mpeg")
            return "mp3"
        } finally {
            try {
                codec?.stop()
                codec?.release()
            } catch (e: Exception) {
                // Already released.
            }
            extractor.release()
            temp.delete()
        }
    }
}
