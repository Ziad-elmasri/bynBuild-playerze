package com.ziadelmasri.playerze

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.BitmapFactory
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

object NowPlaying {
    var title = ""
    var artist = ""
    var art: String? = null
    var lyric = ""
    var fav = false
    var playing = false
    var position = 0L
    var duration = 0L
    var speed = 1f
}

class PlaybackService : Service() {
    companion object {
        var instance: PlaybackService? = null
        private var starting = false
        private var stopRequested = false

        fun start(context: Context) {
            stopRequested = false
            if (starting) return
            val intent = Intent(context, PlaybackService::class.java).setAction("update")
            try {
                starting = true
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (e: Exception) {
                // Android refuses to start it from the background; the next update tries again.
                starting = false
            }
        }

        /** Stopping a service before it has shown its notification crashes, so wait for it. */
        fun stop() {
            val service = instance
            if (service != null && !starting) service.finish() else if (starting) stopRequested = true
        }

        fun action(context: Context, name: String): PendingIntent = PendingIntent.getService(
            context, name.hashCode(),
            Intent(context, PlaybackService::class.java).setAction(name),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
    }

    private lateinit var session: MediaSession
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        session = MediaSession(this, "Playerze")
        session.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = MainActivity.send("play")
            override fun onPause() = MainActivity.send("pause")
            override fun onSkipToNext() = MainActivity.send("next")
            override fun onSkipToPrevious() = MainActivity.send("prev")
            override fun onStop() = MainActivity.send("stop")
            override fun onSeekTo(pos: Long) = MainActivity.send("seek", pos)
        })
        session.isActive = true
        wake = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "playerze:play")
            .apply { setReferenceCounted(false) }
        if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel("play", "Playback", NotificationManager.IMPORTANCE_LOW)
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        starting = false
        refresh()
        val a = intent?.action
        if (a != null && a != "update") MainActivity.send(a)
        if (a == "stop" || stopRequested || MainActivity.channel == null) finish()
        return START_NOT_STICKY
    }

    @Suppress("DEPRECATION")
    fun finish() {
        stopRequested = false
        stopForeground(true)
        stopSelf()
        instance = null
    }

    fun refresh() {
        val n = NowPlaying
        val bitmap = n.art?.let { BitmapFactory.decodeFile(it) }
        val meta = MediaMetadata.Builder()
            // The sung line takes the place of the song name where the system draws it from the session.
            .putString(MediaMetadata.METADATA_KEY_TITLE, if (n.lyric.isNotEmpty()) n.lyric else n.title)
            .putString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE, if (n.lyric.isNotEmpty()) n.lyric else n.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, if (n.lyric.isNotEmpty()) "${n.title} • ${n.artist}" else n.artist)
            .putLong(MediaMetadata.METADATA_KEY_DURATION, n.duration)
        if (bitmap != null) meta.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bitmap)
        session.setMetadata(meta.build())
        session.setPlaybackState(
            PlaybackState.Builder()
                .setActions(
                    PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                        PlaybackState.ACTION_PLAY_PAUSE or PlaybackState.ACTION_SKIP_TO_NEXT or
                        PlaybackState.ACTION_SKIP_TO_PREVIOUS or PlaybackState.ACTION_SEEK_TO or
                        PlaybackState.ACTION_STOP
                )
                .setState(
                    if (n.playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    n.position, if (n.playing) n.speed else 0f
                ).build()
        )

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "play")
        else Notification.Builder(this)
        val open = PendingIntent.getActivity(
            this, 0, packageManager.getLaunchIntentForPackage(packageName)!!, PendingIntent.FLAG_IMMUTABLE
        )
        fun icon(name: String, fallback: Int): Int =
            resources.getIdentifier(name, "drawable", packageName).takeIf { it != 0 } ?: fallback
        @Suppress("DEPRECATION")
        fun button(icon: Int, name: String) =
            Notification.Action.Builder(icon, name, action(this, name)).build()
        val heart = resources.getIdentifier(if (n.fav) "n_heart_on" else "n_heart", "drawable", packageName)
            .takeIf { it != 0 } ?: android.R.drawable.btn_star
        builder.setSmallIcon(android.R.drawable.ic_media_play)
            // The sung line takes the place of the song name, like a karaoke screen.
            .setContentTitle(if (n.lyric.isNotEmpty()) n.lyric else n.title)
            .setContentText(if (n.lyric.isNotEmpty()) "${n.title} • ${n.artist}" else n.artist)
            .setLargeIcon(bitmap)
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOnlyAlertOnce(true)
            .addAction(button(icon("n_rew", android.R.drawable.ic_media_previous), "prev"))
            .addAction(
                if (n.playing) button(icon("n_pause", android.R.drawable.ic_media_pause), "pause")
                else button(icon("n_play", android.R.drawable.ic_media_play), "play")
            )
            .addAction(button(icon("n_fwd", android.R.drawable.ic_media_next), "next"))
            .addAction(button(heart, "fav"))
            .addAction(button(icon("n_close", android.R.drawable.ic_menu_close_clear_cancel), "stop"))
            .setStyle(
                Notification.MediaStyle().setMediaSession(session.sessionToken)
                    .setShowActionsInCompactView(0, 1, 2)
            )
        val notification = builder.build()
        try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(1, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
            } else {
                startForeground(1, notification)
            }
        } catch (e: Exception) {
            // Refused while in the background: keep playing without crashing.
        }
        if (n.playing) wake?.acquire(6 * 60 * 60 * 1000L) else if (wake?.isHeld == true) wake?.release()
    }

    override fun onDestroy() {
        if (wake?.isHeld == true) wake?.release()
        session.release()
        instance = null
        super.onDestroy()
    }
}
