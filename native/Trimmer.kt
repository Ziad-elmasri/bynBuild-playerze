package com.ziadelmasri.playerze

import android.content.ContentValues
import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Cuts any audio Android can decode into an AAC (.m4a) clip, then saves it. */
object Trimmer {
    fun run(context: Context, path: String, startMs: Long, endMs: Long, name: String, use: String) {
        val temp = File(context.cacheDir, "trim_${System.currentTimeMillis()}.m4a")
        try {
            encode(context, path, startMs * 1000, endMs * 1000, temp)
            save(context, temp, name.replace(Regex("[\\\\/:*?\"<>|]"), "_"), use)
        } finally {
            temp.delete()
        }
    }

    private fun encode(context: Context, path: String, startUs: Long, endUs: Long, output: File) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxing = false
        try {
            if (path.startsWith("content:")) extractor.setDataSource(context, Uri.parse(path), null)
            else extractor.setDataSource(path)
            val index = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IllegalStateException("No readable audio track")
            val format = extractor.getTrackFormat(index)
            extractor.selectTrack(index)
            extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val dec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            decoder = dec
            dec.configure(format, null, null, 0)
            dec.start()

            val out = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer = out
            val info = MediaCodec.BufferInfo()
            var rate = 44100
            var inChannels = 2
            var channels = 2
            var floating = false
            var pending: ByteBuffer? = null
            var inputDone = false
            var decodeDone = false
            var endSent = false
            var done = false
            var track = -1
            var frames = 0L
            var lastProgress = System.currentTimeMillis()

            fun readFormat(f: MediaFormat) {
                rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                inChannels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                channels = minOf(inChannels, 2)
                floating = f.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                    f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
            }

            fun startEncoder(): MediaCodec {
                val f = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels)
                f.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                f.setInteger(MediaFormat.KEY_BIT_RATE, 96000 * channels)
                f.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65536)
                val e = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
                encoder = e
                e.configure(f, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                e.start()
                return e
            }

            while (!done) {
                if (System.currentTimeMillis() - lastProgress > 15000) throw IllegalStateException("Codec stopped responding")

                if (!inputDone) {
                    val i = dec.dequeueInputBuffer(5000)
                    if (i >= 0) {
                        val size = extractor.readSampleData(dec.getInputBuffer(i)!!, 0)
                        if (size < 0 || extractor.sampleTime > endUs) {
                            dec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            dec.queueInputBuffer(i, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                if (!decodeDone && pending == null) {
                    val o = dec.dequeueOutputBuffer(info, 5000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        if (encoder == null) readFormat(dec.outputFormat)
                    } else if (o >= 0) {
                        lastProgress = System.currentTimeMillis()
                        if (info.size > 0 && info.presentationTimeUs >= startUs && info.presentationTimeUs < endUs) {
                            if (encoder == null) readFormat(dec.outputFormat)
                            val source = dec.getOutputBuffer(o)!!
                            source.position(info.offset)
                            source.limit(info.offset + info.size)
                            val pcm = source.slice().order(ByteOrder.nativeOrder())
                            val width = if (floating) 4 else 2
                            val count = info.size / (width * inChannels)
                            val copy = ByteBuffer.allocate(count * 2 * channels).order(ByteOrder.nativeOrder())
                            for (frame in 0 until count) {
                                for (c in 0 until channels) {
                                    val at = (frame * inChannels + c) * width
                                    copy.putShort(
                                        if (floating) (pcm.getFloat(at).coerceIn(-1f, 1f) * 32767).toInt().toShort()
                                        else pcm.getShort(at)
                                    )
                                }
                            }
                            copy.flip()
                            pending = copy
                            if (encoder == null) startEncoder()
                        }
                        if (info.presentationTimeUs >= endUs ||
                            info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        ) decodeDone = true
                        dec.releaseOutputBuffer(o, false)
                    }
                }

                val enc = encoder
                if (enc == null) {
                    if (decodeDone) throw IllegalStateException("The selected part has no audio")
                    continue
                }

                val data = pending
                if (!endSent && (data != null || decodeDone)) {
                    val i = enc.dequeueInputBuffer(5000)
                    if (i >= 0) {
                        val target = enc.getInputBuffer(i)!!
                        target.clear()
                        val time = frames * 1_000_000L / rate
                        if (data != null) {
                            val n = minOf(target.capacity(), data.remaining()) / (2 * channels) * (2 * channels)
                            val limit = data.limit()
                            data.limit(data.position() + n)
                            target.put(data)
                            data.limit(limit)
                            if (data.remaining() < 2 * channels) pending = null
                            frames += n / (2 * channels)
                            enc.queueInputBuffer(i, 0, n, time, 0)
                        } else {
                            enc.queueInputBuffer(i, 0, 0, time, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            endSent = true
                        }
                    }
                }

                while (true) {
                    val o = enc.dequeueOutputBuffer(info, 0)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        track = out.addTrack(enc.outputFormat)
                        out.start()
                        muxing = true
                    } else if (o >= 0) {
                        lastProgress = System.currentTimeMillis()
                        val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                        if (!config && info.size > 0 && muxing) out.writeSampleData(track, enc.getOutputBuffer(o)!!, info)
                        val last = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        enc.releaseOutputBuffer(o, false)
                        if (last) {
                            done = true
                            break
                        }
                    } else {
                        break
                    }
                }
            }
            out.stop()
            muxing = false
        } finally {
            try {
                if (muxing) muxer?.stop()
            } catch (e: Exception) {
                // The original error is the one worth reporting.
            }
            muxer?.release()
            decoder?.release()
            encoder?.release()
            extractor.release()
        }
    }

    @Suppress("DEPRECATION")
    fun save(context: Context, file: File, name: String, use: String) {
        val folder = when (use) {
            "ringtone" -> Environment.DIRECTORY_RINGTONES
            "notification" -> Environment.DIRECTORY_NOTIFICATIONS
            "alarm" -> Environment.DIRECTORY_ALARMS
            else -> Environment.DIRECTORY_MUSIC
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.TITLE, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "audio/mp4")
            put(MediaStore.Audio.Media.IS_RINGTONE, use == "ringtone")
            put(MediaStore.Audio.Media.IS_NOTIFICATION, use == "notification")
            put(MediaStore.Audio.Media.IS_ALARM, use == "alarm")
            put(MediaStore.Audio.Media.IS_MUSIC, use == "clip")
        }
        if (Build.VERSION.SDK_INT >= 29) {
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, "$name.m4a")
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/Playerze")
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(folder), "Playerze").apply { mkdirs() }
            var target = File(dir, "$name.m4a")
            var n = 1
            while (target.exists()) target = File(dir, "$name ${n++}.m4a")
            file.copyTo(target)
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, target.name)
            values.put(MediaStore.MediaColumns.DATA, target.path)
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Could not save the clip")
        if (Build.VERSION.SDK_INT >= 29) {
            resolver.openOutputStream(uri)!!.use { output -> file.inputStream().use { it.copyTo(output) } }
        }
        val type = when (use) {
            "ringtone" -> RingtoneManager.TYPE_RINGTONE
            "notification" -> RingtoneManager.TYPE_NOTIFICATION
            "alarm" -> RingtoneManager.TYPE_ALARM
            else -> return
        }
        RingtoneManager.setActualDefaultRingtoneUri(context, type, uri)
    }
}
