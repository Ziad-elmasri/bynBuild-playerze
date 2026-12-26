package com.ziadelmasri.playerze

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.audiofx.Visualizer
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.min

/** Reads the loudness of the sound that is playing now, in 32 bands, for the music visualiser. */
object Viz {
    private var visualizer: Visualizer? = null
    private var fft = ByteArray(0)
    private const val BANDS = 32

    /** "ok", "asked" (permission being requested) or throws when this phone cannot do it. */
    fun start(activity: Activity): String {
        if (visualizer != null) return "ok"
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 78)
            return "asked"
        }
        val v = Visualizer(0)
        val size = Visualizer.getCaptureSizeRange()
        v.captureSize = if (256 in size[0]..size[1]) 256 else size[0]
        v.enabled = true
        fft = ByteArray(v.captureSize)
        visualizer = v
        return "ok"
    }

    fun stop() {
        try {
            visualizer?.enabled = false
            visualizer?.release()
        } catch (e: Exception) {
            // Already released.
        }
        visualizer = null
    }

    /** 32 values from 0 to 255, low notes first. Empty when not running. */
    fun frame(): ByteArray {
        val v = visualizer ?: return ByteArray(0)
        if (v.getFft(fft) != Visualizer.SUCCESS) return ByteArray(0)
        val bins = fft.size / 2 - 1
        val out = ByteArray(BANDS)
        for (b in 0 until BANDS) {
            // Bands widen towards the treble, like hearing does.
            val from = 1 + (bins * Math.pow(b / BANDS.toDouble(), 2.0)).toInt()
            val to = 1 + (bins * Math.pow((b + 1) / BANDS.toDouble(), 2.0)).toInt()
            var peak = 0.0
            for (k in from..min(maxOf(to, from), bins)) {
                peak = maxOf(peak, hypot(fft[2 * k].toDouble(), fft[2 * k + 1].toDouble()))
            }
            val level = (ln(1.0 + peak) / ln(1.0 + 181.0)) * 255.0
            out[b] = level.coerceIn(0.0, 255.0).toInt().toByte()
        }
        return out
    }
}
