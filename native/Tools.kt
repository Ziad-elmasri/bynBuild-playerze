package com.ziadelmasri.playerze

import android.content.ContentValues
import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.nio.ByteBuffer

/** Fast tools that copy sound and picture without decoding them again. */
object Tools {
    private fun clean(name: String) = name.replace(Regex("[\\\\/:*?\"<>|]"), "_").trim().ifEmpty { "file" }

    private fun open(context: Context, path: String): MediaExtractor {
        val e = MediaExtractor()
        if (path.startsWith("content:")) e.setDataSource(context, Uri.parse(path), null) else e.setDataSource(path)
        return e
    }

    /**
     * The sound of a video as an audio file. An AAC track (nearly every video) is copied as it is, so even a
     * very large video takes a moment. Any other sound format is converted to AAC. Android cannot make MP3.
     */
    fun audioOf(context: Context, path: String, name: String): String {
        val extractor = open(context, path)
        try {
            val index = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IllegalStateException("This video has no sound")
            val format = extractor.getTrackFormat(index)
            if (format.getString(MediaFormat.KEY_MIME) != "audio/mp4a-latm") {
                extractor.release()
                Trimmer.run(context, path, 0, 86_400_000L, clean(name), "clip")
                return "converted"
            }
            extractor.selectTrack(index)
            val temp = File(context.cacheDir, "audio_${System.nanoTime()}.m4a")
            try {
                val muxer = MediaMuxer(temp.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                val track = muxer.addTrack(format)
                muxer.start()
                val buffer = ByteBuffer.allocateDirect(1 shl 20)
                val info = android.media.MediaCodec.BufferInfo()
                while (true) {
                    buffer.clear()
                    val size = extractor.readSampleData(buffer, 0)
                    if (size < 0) break
                    info.set(0, size, extractor.sampleTime, if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) android.media.MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    muxer.writeSampleData(track, buffer, info)
                    extractor.advance()
                }
                muxer.stop()
                muxer.release()
                Trimmer.save(context, temp, clean(name), "clip")
            } finally {
                temp.delete()
            }
            return "copied"
        } finally {
            try {
                extractor.release()
            } catch (e: Exception) {
                // Already released.
            }
        }
    }

    /** A piece of a video with its picture and sound, copied without re-encoding. Starts at the key frame at or before [startMs]. */
    fun cutVideo(context: Context, path: String, startMs: Long, endMs: Long, name: String) {
        val extractor = open(context, path)
        val temp = File(context.cacheDir, "cut_${System.nanoTime()}.mp4")
        try {
            val retriever = MediaMetadataRetriever()
            val rotation = try {
                if (path.startsWith("content:")) retriever.setDataSource(context, Uri.parse(path)) else retriever.setDataSource(path)
                retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            } catch (e: Exception) {
                0
            } finally {
                retriever.release()
            }
            val muxer = MediaMuxer(temp.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer.setOrientationHint(rotation)
            val map = HashMap<Int, Int>()
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    map[i] = muxer.addTrack(extractor.getTrackFormat(i))
                    extractor.selectTrack(i)
                }
            }
            if (map.isEmpty()) throw IllegalStateException("Nothing to cut")
            extractor.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            muxer.start()
            val buffer = ByteBuffer.allocateDirect(4 shl 20)
            val info = android.media.MediaCodec.BufferInfo()
            var base = -1L
            while (true) {
                buffer.clear()
                val size = extractor.readSampleData(buffer, 0)
                if (size < 0) break
                val time = extractor.sampleTime
                if (time > endMs * 1000) break
                if (base < 0) base = time
                val track = map[extractor.sampleTrackIndex]
                if (track != null) {
                    info.set(0, size, time - base, if (extractor.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) android.media.MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    muxer.writeSampleData(track, buffer, info)
                }
                extractor.advance()
            }
            muxer.stop()
            muxer.release()
            put(context, temp, clean(name) + ".mp4", "video/mp4")
        } finally {
            extractor.release()
            temp.delete()
        }
    }

    /** Puts a finished file where the phone's gallery and music apps look: Music, Movies or Download, in a Playerze folder. */
    fun put(context: Context, file: File, fileName: String, mime: String): String {
        val (collection, folder) = when {
            mime.startsWith("video/") -> Pair(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MOVIES)
            mime.startsWith("audio/") -> Pair(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, Environment.DIRECTORY_MUSIC)
            else -> Pair(if (Build.VERSION.SDK_INT >= 29) MediaStore.Downloads.EXTERNAL_CONTENT_URI else null, Environment.DIRECTORY_DOWNLOADS)
        }
        if (Build.VERSION.SDK_INT >= 29 && collection != null) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$folder/Playerze")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(collection, values) ?: throw IllegalStateException("Could not save the file")
            resolver.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out, 1 shl 20) } }
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            return uri.toString()
        }
        val dir = File(Environment.getExternalStoragePublicDirectory(folder), "Playerze").apply { mkdirs() }
        var target = File(dir, fileName)
        var n = 1
        while (target.exists()) target = File(dir, "${fileName.substringBeforeLast('.')} ${n++}.${fileName.substringAfterLast('.', "")}")
        file.copyTo(target)
        MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf(mime), null)
        return target.path
    }
}
