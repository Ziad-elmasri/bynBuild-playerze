package com.ziadelmasri.playerze

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.media.PlaybackParams
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Plays the ending of the old song with Android's own player while the next one starts, so the two blend. */
object Tail {
    private var player: MediaPlayer? = null

    /** Seeks to the exact spot (not the nearest earlier key point, which repeats a piece) and waits until it is there. */
    private fun seekExact(p: MediaPlayer, posMs: Int) {
        val done = CountDownLatch(1)
        p.setOnSeekCompleteListener { done.countDown() }
        if (Build.VERSION.SDK_INT >= 26) p.seekTo(posMs.toLong(), MediaPlayer.SEEK_CLOSEST) else p.seekTo(posMs)
        done.await(1500, TimeUnit.MILLISECONDS)
    }

    // Not synchronized as a whole: the seek callbacks arrive on the main thread, which must stay free.
    fun prepare(context: Context, path: String, posMs: Int, session: Int, speed: Float): Boolean {
        release()
        val p = MediaPlayer()
        return try {
            p.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            if (session > 0) p.audioSessionId = session
            if (path.startsWith("content:")) p.setDataSource(context, Uri.parse(path)) else p.setDataSource(path)
            p.prepare()
            p.setVolume(0f, 0f)
            seekExact(p, posMs)
            // Open the sound output now, silently, so the real start a moment later has no warm-up gap.
            p.start()
            if (speed != 1f && Build.VERSION.SDK_INT >= 23) p.playbackParams = PlaybackParams().setSpeed(speed)
            Thread.sleep(150)
            p.pause()
            seekExact(p, posMs)
            p.setVolume(1f, 1f)
            synchronized(this) { player = p }
            true
        } catch (e: Exception) {
            try {
                p.release()
            } catch (x: Exception) {
                // Already gone.
            }
            false
        }
    }

    @Synchronized
    fun play(): Boolean = try {
        player?.start()
        player != null
    } catch (e: Exception) {
        false
    }

    @Synchronized
    fun volume(v: Float) {
        try {
            player?.setVolume(v, v)
        } catch (e: Exception) {
            // Released meanwhile.
        }
    }

    @Synchronized
    fun position(): Int = try {
        player?.currentPosition ?: -1
    } catch (e: Exception) {
        -1
    }

    @Synchronized
    fun release() {
        val p = player ?: return
        player = null
        try {
            p.stop()
        } catch (e: Exception) {
            // Not started.
        }
        try {
            p.release()
        } catch (e: Exception) {
            // Already released.
        }
    }
}
