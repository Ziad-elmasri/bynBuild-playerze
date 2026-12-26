package com.ziadelmasri.playerze

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import android.Manifest
import android.app.ActivityManager
import android.app.AppOpsManager
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import android.view.OrientationEventListener
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        var channel: MethodChannel? = null

        // The Flutter engine, the player and these audio objects outlive the window: closing the
        // app while music plays must not leave a second, invisible player behind.
        var engine: FlutterEngine? = null
        private var pluginsReady = false
        private var noisyReady = false
        private lateinit var appContext: Context
        private var videoActive = false
        private var playing = false
        private var videoW = 16
        private var videoH = 9
        private var eq: Equalizer? = null
        private var bass: BassBoost? = null
        private var loud: LoudnessEnhancer? = null
        private var hasFocus = false
        private var mix = false
        private var resumeOnFocus = false
        private var focusRequest: AudioFocusRequest? = null
        private val audio by lazy { appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager }
        private val session by lazy { audio.generateAudioSessionId() }
        private var crashHandlerSet = false
        private val io = Executors.newFixedThreadPool(2)

        /** Song analysis runs one at a time, so two decoders never compete. */
        private val analysis = Executors.newSingleThreadExecutor { r ->
            // Low priority, so measuring a song can never starve the sound that is playing.
            Thread {
                android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
                r.run()
            }
        }
        private val scanner = Executors.newSingleThreadExecutor()

        private val noisy: BroadcastReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) = send("pause")
        }
        private val ui = Handler(Looper.getMainLooper())

        fun send(name: String, arg: Any? = null) {
            ui.post { channel?.invokeMethod(name, arg) }
        }

        val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
            // Written to the crash report, to see what another app did to the sound.
            send("focusLog", "focus change=$change mix=$mix mode=${audio.mode} music volume=${audio.getStreamVolume(AudioManager.STREAM_MUSIC)} muted=${audio.isStreamMute(AudioManager.STREAM_MUSIC)}")
            // "Play together with other apps": nothing another app does may pause or mute this one.
            if (mix) return@OnAudioFocusChangeListener
            when (change) {
                AudioManager.AUDIOFOCUS_LOSS -> {
                    hasFocus = false
                    resumeOnFocus = false
                    send("pause")
                }
                AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                    if (playing) resumeOnFocus = true
                    send("pause")
                }
                AudioManager.AUDIOFOCUS_GAIN -> {
                    if (resumeOnFocus) {
                        resumeOnFocus = false
                        send("play")
                    }
                    // Game modes can leave our output silent after they release the speaker.
                    send("reloadAudio")
                }
            }
            Unit
        }
    }

    private var permResult: MethodChannel.Result? = null
    private var pickResult: MethodChannel.Result? = null
    private var angle = 0
    private val releaseOrientation = Runnable { requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED }
    private var orientation: OrientationEventListener? = null


    override fun onCreate(savedInstanceState: Bundle?) {
        appContext = applicationContext
        val running = engine != null
        super.onCreate(savedInstanceState)
        recordCrashes()
        send("focusLog", "window opened: engine kept=$running playing=$playing")
        // The engine already runs: tell it about a file that opened this window.
        if (running) {
            viewData(intent)?.let {
                ui.postDelayed({ send("open", it) }, 400)
                intent.action = null
            }
        }
        if (!noisyReady) {
            noisyReady = true
            applicationContext.registerReceiver(noisy, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        }
        orientation = object : OrientationEventListener(this) {
            override fun onOrientationChanged(value: Int) {
                if (value != ORIENTATION_UNKNOWN) angle = value
            }
        }
    }

    override fun onResume() {
        super.onResume()
        orientation?.enable()
        send("focusLog", "app visible: ${soundState()}")
    }

    override fun onPause() {
        orientation?.disable()
        send("focusLog", "app hidden: ${soundState()}")
        super.onPause()
    }

    /** One line about the phone's sound state, for the crash report. */
    private fun soundState(): String = try {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        "mode=${am.mode} music volume=${am.getStreamVolume(AudioManager.STREAM_MUSIC)} muted=${am.isStreamMute(AudioManager.STREAM_MUSIC)} mic muted=${am.isMicrophoneMute} playing=$playing"
    } catch (e: Exception) {
        "unknown"
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? {
        engine?.let { return it }
        return FlutterEngine(context.applicationContext).also { engine = it }
    }

    // Closing the window leaves the engine, and with it the music, running.
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        if (!pluginsReady) {
            pluginsReady = true
            super.configureFlutterEngine(flutterEngine)
        }
        if (channel == null) channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "playerze")
        // Every new window takes over the calls.
        channel?.setMethodCallHandler { call, result ->
            try {
                handle(call, result)
            } catch (e: Exception) {
                result.error("native", e.message, null)
            }
        }
    }

    private fun background(result: MethodChannel.Result, pool: java.util.concurrent.Executor = io, work: () -> Any?) {
        pool.execute {
            try {
                val value = work()
                ui.post { result.success(value) }
            } catch (e: Throwable) {
                // Throwable also covers running out of memory on huge pictures.
                ui.post { result.error("native", e.toString(), null) }
            }
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "dirs" -> result.success(mapOf("files" to filesDir.path, "cache" to cacheDir.path))
            "permission" -> requestMedia(result)
            "allFiles" -> result.success(allFiles(call.argument<Boolean>("request") == true))
            "scan" -> {
                val deep = call.argument<Boolean>("deep") == true
                scanner.execute {
                    try {
                        val list = scan(deep)
                        ui.post { result.success(list) }
                    } catch (e: Exception) {
                        ui.post { result.error("scan", e.message, null) }
                    }
                }
            }
            "thumb" -> {
                val path = call.argument<String>("path")!!
                val video = call.argument<Boolean>("video") == true
                background(result) { thumb(path, video) }
            }
            "rescan" -> {
                val paths = call.argument<List<String>>("paths")!!.toTypedArray()
                var left = paths.size
                MediaScannerConnection.scanFile(applicationContext, paths, null) { _, _ ->
                    ui.post { if (--left == 0) result.success(null) }
                }
            }
            "share" -> share(call.argument<String>("path")!!, call.argument<Boolean>("video") == true, result)
            "pick" -> {
                pickResult?.success(null)
                pickResult = result
                val i = Intent(Intent.ACTION_OPEN_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(call.argument<String>("type") ?: "*/*")
                startActivityForResult(i, 7)
            }
            "audioOf" -> {
                val path = call.argument<String>("path")!!
                val name = call.argument<String>("name") ?: "audio"
                if (Build.VERSION.SDK_INT < 29 && !granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) {
                    result.error("convert", "Storage permission is required", null)
                } else {
                    val mp3 = call.argument<Boolean>("mp3") == true
                    val kbps = call.argument<Number>("kbps")?.toInt() ?: 192
                    background(result) {
                        if (mp3) Mp3.convert(applicationContext, path, name, kbps) else Tools.audioOf(applicationContext, path, name)
                    }
                }
            }
            "appVersion" -> {
                val info = packageManager.getPackageInfo(packageName, 0)
                result.success(mapOf("name" to (info.versionName ?: ""), "code" to Updater.installedCode(this)))
            }
            "updateDir" -> {
                val dir = File(cacheDir, "update")
                dir.mkdirs()
                result.success(dir.absolutePath)
            }
            "installApk" -> {
                val path = call.argument<String>("path")!!
                val app = applicationContext
                background(result) { Updater.install(app, path) }
            }
            "installSettings" -> {
                Updater.openInstallSettings(this)
                result.success(null)
            }
            "updateSchedule" -> {
                Updater.schedule(
                    applicationContext,
                    call.argument<String>("repo") ?: "",
                    call.argument<Number>("build")?.toLong() ?: 0L,
                    call.argument<Boolean>("enabled") == true,
                    call.argument<Boolean>("arabic") != false
                )
                result.success(null)
            }
            "notifications" -> {
                val allowed = Build.VERSION.SDK_INT < 33 || granted(Manifest.permission.POST_NOTIFICATIONS)
                if (!allowed && call.argument<Boolean>("request") == true) {
                    requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 79)
                }
                result.success(allowed)
            }
            "vizStart" -> {
                try {
                    result.success(Viz.start(this))
                } catch (e: Throwable) {
                    result.error("viz", e.toString(), null)
                }
            }
            "vizStop" -> {
                Viz.stop()
                result.success(null)
            }
            "vizFrame" -> result.success(Viz.frame())
            "directStart" -> {
                if (!Direct.allowed(this)) result.success(mapOf("asked" to "1"))
                else background(result) { Direct.start(applicationContext) }
            }
            "directStop" -> {
                Direct.stop()
                Direct.leave(applicationContext)
                result.success(null)
            }
            "directJoin" -> {
                val ssid = call.argument<String>("ssid")!!
                val pass = call.argument<String>("pass")!!
                if (!Direct.allowed(this)) result.success(false)
                else background(result) { Direct.join(applicationContext, ssid, pass) }
            }
            "cutVideo" -> {
                val path = call.argument<String>("path")!!
                val start = call.argument<Number>("start")!!.toLong()
                val end = call.argument<Number>("end")!!.toLong()
                val name = call.argument<String>("name") ?: "clip"
                if (Build.VERSION.SDK_INT < 29 && !granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) {
                    result.error("cut", "Storage permission is required", null)
                } else {
                    background(result) {
                        Tools.cutVideo(applicationContext, path, start, end, name)
                        "ok"
                    }
                }
            }
            "saveIncoming" -> {
                val path = call.argument<String>("path")!!
                val name = call.argument<String>("name") ?: "file"
                val mime = call.argument<String>("mime") ?: "application/octet-stream"
                background(result) {
                    val file = File(path)
                    try {
                        Tools.put(applicationContext, file, name, mime)
                    } finally {
                        file.delete()
                    }
                    "ok"
                }
            }
            "trim" -> {
                val path = call.argument<String>("path")!!
                val start = call.argument<Number>("start")!!.toLong()
                val end = call.argument<Number>("end")!!.toLong()
                val name = call.argument<String>("name")!!
                val use = call.argument<String>("use")!!
                if (use != "clip" && !Settings.System.canWrite(this)) {
                    startActivity(Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:$packageName")))
                    result.success("permission")
                } else if (Build.VERSION.SDK_INT < 29 && !granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) {
                    result.error("trim", "Storage permission is required", null)
                } else {
                    background(result) {
                        Trimmer.run(applicationContext, path, start, end, name, use)
                        "ok"
                    }
                }
            }
            "saveImage" -> {
                val bytes = call.argument<ByteArray>("bytes")!!
                background(result) { saveImage(bytes) }
            }
            "initial" -> {
                result.success(viewData(intent))
                intent?.action = null
            }
            "state" -> {
                playing = call.argument<Boolean>("playing") == true
                mix = call.argument<Boolean>("mix") == true
                if (mix) dropFocus()
                videoActive = call.argument<Boolean>("video") == true
                videoW = call.argument<Int>("w") ?: 16
                videoH = call.argument<Int>("h") ?: 9
                if (playing) focus()
                if (!isDestroyed && Build.VERSION.SDK_INT >= 26 && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) {
                    setPictureInPictureParams(pipParams())
                }
                result.success(null)
            }
            "notify" -> {
                NowPlaying.title = call.argument<String>("title") ?: ""
                NowPlaying.artist = call.argument<String>("artist") ?: ""
                NowPlaying.art = call.argument<String>("art")
                NowPlaying.lyric = call.argument<String>("lyric") ?: ""
                NowPlaying.fav = call.argument<Boolean>("fav") == true
                NowPlaying.playing = call.argument<Boolean>("playing") == true
                NowPlaying.position = call.argument<Number>("position")?.toLong() ?: 0L
                NowPlaying.duration = call.argument<Number>("duration")?.toLong() ?: 0L
                NowPlaying.speed = call.argument<Number>("speed")?.toFloat() ?: 1f
                PlayerWidget.progress(applicationContext, NowPlaying.position, NowPlaying.duration)
                PlayerWidget.lyric(applicationContext, NowPlaying.lyric)
                PlayerWidget.publish(
                    applicationContext, NowPlaying.title, NowPlaying.artist, NowPlaying.art, NowPlaying.playing, true
                )
                val service = PlaybackService.instance
                if (service != null) {
                    service.refresh()
                } else if (NowPlaying.playing) {
                    PlaybackService.start(this)
                }
                result.success(null)
            }
            "stopService" -> {
                PlayerWidget.publish(applicationContext, null, null, null, false, false)
                PlaybackService.stop()
                result.success(null)
            }
            "web" -> {
                startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url")!!)))
                result.success(null)
            }
            "crashReport" -> background(result) { crashReport() }
            "trail" -> {
                trail(call.arguments as? String ?: "")
                result.success(null)
            }
            "widgetProgress" -> {
                PlayerWidget.progress(
                    applicationContext,
                    call.argument<Number>("position")?.toLong() ?: 0L,
                    call.argument<Number>("duration")?.toLong() ?: 0L
                )
                result.success(null)
            }
            "pinWidget" -> result.success(PlayerWidget.pin(this, call.argument<String>("kind")!!))
            "widgetStyle" -> {
                PlayerWidget.style(
                    applicationContext,
                    call.argument<String>("mode") ?: "cover",
                    call.argument<Number>("c1")!!.toInt(),
                    call.argument<Number>("c2")!!.toInt(),
                    call.argument<String>("image") ?: "",
                    call.argument<Number>("opacity")?.toFloat() ?: 1f,
                    call.argument<String>("look") ?: "solid",
                    call.argument<Number>("glass")?.toFloat() ?: 0.6f,
                    call.argument<Boolean>("tint") != false,
                    call.argument<Boolean>("lyricOn") != false,
                    call.argument<String>("flexShape") ?: "player"
                )
                result.success(null)
            }
            "pip" -> {
                if (pipSupported() && !pipAllowed()) {
                    openPipSettings()
                    result.success("permission")
                } else {
                    result.success(if (enterPip()) "ok" else "unsupported")
                }
            }
            "orient" -> {
                orient(call.argument<String>("mode") ?: "auto")
                result.success(null)
            }
            "status" -> result.success(phoneStatus())
            "lowRam" -> {
                val manager = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
                val info = android.app.ActivityManager.MemoryInfo()
                manager.getMemoryInfo(info)
                result.success(manager.isLowRamDevice || info.totalMem < 3_200_000_000L)
            }
            "mixProfile" -> {
                val path = call.argument<String>("path")!!
                background(result, analysis) {
                    guard("analysis", true)
                    val r = Analyzer.profile(path)
                    guard("analysis", false)
                    r
                }
            }
            "tailPrepare" -> {
                val path = call.argument<String>("path")!!
                val pos = call.argument<Int>("pos") ?: 0
                val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
                background(result) { Tail.prepare(applicationContext, path, pos, session, speed) }
            }
            "tailPlay" -> result.success(Tail.play())
            "tailVolume" -> {
                Tail.volume((call.argument<Double>("v") ?: 1.0).toFloat())
                result.success(null)
            }
            "tailPosition" -> result.success(Tail.position())
            "tailStop" -> {
                Tail.release()
                result.success(null)
            }
            "mixGuard" -> {
                guard("mix", call.argument<Boolean>("on") == true)
                result.success(null)
            }
            "mixCrashed" -> {
                val hit = listOf("mix", "analysis").firstOrNull { File(filesDir, "guard.$it").exists() } ?: ""
                File(filesDir, "guard.mix").delete()
                File(filesDir, "guard.analysis").delete()
                result.success(hit)
            }
            "brightness" -> {
                val value = call.argument<Number>("value")?.toFloat()
                val params = window.attributes
                if (value != null) {
                    params.screenBrightness = value
                    window.attributes = params
                }
                var current = window.attributes.screenBrightness
                if (current < 0) {
                    current = Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255f
                }
                result.success(current.toDouble().coerceIn(0.0, 1.0))
            }
            "volume" -> {
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val value = call.argument<Number>("value")?.toDouble()
                if (value != null) {
                    audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(value * max).toInt(), 0)
                }
                result.success(audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max)
            }
            "session" -> result.success(session)
            "effects" -> result.success(effects(call))
            else -> result.notImplemented()
        }
    }

    // ---------- permissions ----------
    /** Battery level, charging and the kind of connection, for the video player. */
    private fun phoneStatus(): Map<String, Any?> {
        val intent = applicationContext.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val plugged = intent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        var network = ""
        try {
            val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val active = manager.activeNetwork?.let { manager.getNetworkCapabilities(it) }
            network = when {
                active == null -> "none"
                active.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
                active.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
                else -> "other"
            }
        } catch (e: SecurityException) {
            // The connection is simply not shown.
        }
        return mapOf(
            "battery" to (if (level >= 0 && scale > 0) level * 100 / scale else null),
            "charging" to (plugged != 0),
            "network" to network
        )
    }

    private fun orient(mode: String) {
        ui.removeCallbacks(releaseOrientation)
        val autoRotate = Settings.System.getInt(contentResolver, Settings.System.ACCELEROMETER_ROTATION, 0) == 1
        requestedOrientation = when (mode) {
            "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            "current" -> when (angle) {
                in 45..134 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
                in 135..224 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_PORTRAIT
                in 225..314 -> ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                else -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            }
            // Leaving the player: follow the sensor only if the user turned auto-rotate on.
            // Otherwise stand upright first, then hand control back to the system.
            else -> if (autoRotate) ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            else ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        if (mode == "auto" && !autoRotate) ui.postDelayed(releaseOrientation, 1200)
    }

    private fun mediaPermissions() = if (Build.VERSION.SDK_INT >= 33)
        arrayOf(Manifest.permission.READ_MEDIA_AUDIO, Manifest.permission.READ_MEDIA_VIDEO)
    else if (Build.VERSION.SDK_INT >= 29)
        arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
    else
        arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE)

    private fun granted(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun hasMedia() = mediaPermissions().any { granted(it) } ||
        (Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager())

    private fun requestMedia(result: MethodChannel.Result) {
        val wanted = mediaPermissions().toMutableList()
        if (Build.VERSION.SDK_INT >= 33) wanted.add(Manifest.permission.POST_NOTIFICATIONS)
        val missing = wanted.filter { !granted(it) }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        permResult?.success(hasMedia())
        permResult = result
        requestPermissions(missing.toTypedArray(), 5)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 5) {
            permResult?.success(hasMedia())
            permResult = null
        }
    }

    private fun allFiles(request: Boolean): Boolean {
        if (Build.VERSION.SDK_INT >= 30) {
            if (Environment.isExternalStorageManager()) return true
            if (request) {
                try {
                    startActivity(
                        Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName"))
                    )
                } catch (e: Exception) {
                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                }
            }
            return false
        }
        if (granted(Manifest.permission.WRITE_EXTERNAL_STORAGE)) return true
        if (request) requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), 6)
        return false
    }

    // ---------- library ----------
    private fun scan(deep: Boolean): List<Map<String, Any?>> {
        val out = LinkedHashMap<String, Map<String, Any?>>()
        query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, false, out)
        query(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true, out)
        if (deep && (Build.VERSION.SDK_INT < 30 || Environment.isExternalStorageManager())) {
            val roots = getExternalFilesDirs(null).filterNotNull()
                .map { File(it.path.substringBefore("/Android/data")) }
            for (root in roots) walk(root, false, 0, out)
        }
        return out.values.toList()
    }

    private fun query(uri: Uri, video: Boolean, out: MutableMap<String, Map<String, Any?>>) {
        val columns = mutableListOf("_data", "title", "_display_name", "duration", "_size", "date_added")
        if (video) columns.addAll(listOf("width", "height")) else columns.addAll(listOf("artist", "album"))
        contentResolver.query(uri, columns.toTypedArray(), null, null, null)?.use { c ->
            fun text(name: String): String? {
                val i = c.getColumnIndex(name)
                return if (i < 0) null else c.getString(i)
            }
            fun number(name: String) = text(name)?.toLongOrNull() ?: 0L
            while (c.moveToNext()) {
                val path = text("_data") ?: continue
                if (!File(path).exists()) continue
                val file = File(path).nameWithoutExtension
                out[path] = mapOf(
                    "path" to path,
                    "title" to (if (video) file else text("title") ?: file),
                    "artist" to text("artist"),
                    "album" to text("album"),
                    "duration" to number("duration"),
                    "size" to number("_size"),
                    "added" to number("date_added"),
                    "width" to number("width"),
                    "height" to number("height"),
                    "video" to video,
                    "hidden" to false
                )
            }
        }
    }

    private val audioExt = setOf(
        "mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus", "wma", "amr", "aiff", "aif", "ape",
        "alac", "mka", "mid", "ac3", "dts", "wv", "tta", "caf", "mpc", "m4b", "ra", "au"
    )
    private val videoExt = setOf(
        "mp4", "mkv", "avi", "mov", "wmv", "flv", "webm", "m4v", "3gp", "3g2", "ts", "m2ts", "mts",
        "mpg", "mpeg", "vob", "ogv", "rm", "rmvb", "asf", "divx", "f4v", "mxf"
    )

    private fun walk(dir: File, hiddenParent: Boolean, depth: Int, out: MutableMap<String, Map<String, Any?>>) {
        if (depth > 12 || dir.path.endsWith("/Android/data") || dir.path.endsWith("/Android/obb")) return
        val files = dir.listFiles() ?: return
        val hiddenDir = hiddenParent || dir.name.startsWith(".") || files.any { it.name == ".nomedia" }
        for (f in files) {
            if (f.isDirectory) {
                walk(f, hiddenDir, depth + 1, out)
                continue
            }
            val ext = f.extension.lowercase()
            val video = ext in videoExt
            if ((!video && ext !in audioExt) || out.containsKey(f.path) || f.length() == 0L) continue
            var duration = 0L
            var width = 0L
            var height = 0L
            val r = MediaMetadataRetriever()
            try {
                r.setDataSource(f.path)
                duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                width = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toLongOrNull() ?: 0L
                height = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toLongOrNull() ?: 0L
            } catch (e: Exception) {
                // Android cannot read this format's details; the player engine still can.
            } finally {
                r.release()
            }
            out[f.path] = mapOf(
                "path" to f.path, "title" to f.nameWithoutExtension, "artist" to null, "album" to null,
                "duration" to duration, "size" to f.length(), "added" to f.lastModified() / 1000,
                "width" to width, "height" to height, "video" to video,
                "hidden" to (hiddenDir || f.name.startsWith("."))
            )
        }
    }

    private fun thumb(path: String, video: Boolean): String? {
        val key = "t_" + Integer.toHexString(path.hashCode()) + "_" + File(path).lastModified()
        val file = File(cacheDir, "$key.jpg")
        if (file.exists()) return file.path
        val none = File(cacheDir, "$key.none")
        if (none.exists()) return null
        val r = MediaMetadataRetriever()
        var bitmap: Bitmap? = null
        try {
            r.setDataSource(path)
            bitmap = if (video) {
                val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                // Ask for a small frame: a full 4K frame can exhaust memory.
                if (Build.VERSION.SDK_INT >= 27) {
                    r.getScaledFrameAtTime(ms * 100, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 480, 480)
                } else {
                    r.getFrameAtTime(ms * 100)
                }
            } else {
                r.embeddedPicture?.let { decodeSmall(it) }
            }
        } catch (e: Throwable) {
            bitmap = null
        } finally {
            r.release()
        }
        val b = bitmap
        if (b == null) {
            none.createNewFile()
            return null
        }
        val scale = minOf(1f, 480f / maxOf(b.width, b.height))
        val small = Bitmap.createScaledBitmap(
            b, maxOf(1, (b.width * scale).toInt()), maxOf(1, (b.height * scale).toInt()), true
        )
        file.outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 85, it) }
        return file.path
    }

    /** Decodes large embedded covers at a reduced size to save memory. */
    private fun decodeSmall(bytes: ByteArray): Bitmap? {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
        var sample = 1
        while (maxOf(options.outWidth, options.outHeight) / (sample * 2) >= 480) sample *= 2
        options.inJustDecodeBounds = false
        options.inSampleSize = sample
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
    }

    private fun saveImage(bytes: ByteArray): Boolean {
        val name = "Playerze_${System.currentTimeMillis()}.jpg"
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.Images.Media.DISPLAY_NAME, name)
                put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Playerze")
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) } ?: return false
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Playerze")
            dir.mkdirs()
            val file = File(dir, name)
            file.writeBytes(bytes)
            MediaScannerConnection.scanFile(applicationContext, arrayOf(file.path), null, null)
        }
        return true
    }

    private fun share(path: String, video: Boolean, result: MethodChannel.Result) {
        MediaScannerConnection.scanFile(applicationContext, arrayOf(path), null) { _, uri ->
            ui.post {
                if (uri == null) {
                    result.success(false)
                } else {
                    val send = Intent(Intent.ACTION_SEND)
                        .setType(if (video) "video/*" else "audio/*")
                        .putExtra(Intent.EXTRA_STREAM, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    startActivity(Intent.createChooser(send, null))
                    result.success(true)
                }
            }
        }
    }

    private fun displayName(uri: Uri): String {
        if (uri.scheme == "content") {
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) return it.getString(0) ?: "media"
                }
            } catch (e: Exception) {
                return "media"
            }
        }
        return uri.lastPathSegment ?: "media"
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7) return
        val result = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        background(result) {
            val dir = File(filesDir, "picked").apply { mkdirs() }
            val safe = displayName(uri).replace('/', '_')
            val file = File(dir, "${System.currentTimeMillis()}_$safe")
            contentResolver.openInputStream(uri)!!.use { input -> file.outputStream().use { input.copyTo(it) } }
            file.path
        }
    }

    // ---------- open with ----------
    private fun viewData(i: Intent?): Map<String, Any?>? {
        // The "new update" notification.
        if (i?.action == Updater.ACTION_OPEN) return mapOf("update" to true)
        // Text shared from the browser is offered as lyrics.
        if (i?.action == Intent.ACTION_SEND && i.type == "text/plain") {
            val text = i.getStringExtra(Intent.EXTRA_TEXT) ?: return null
            return mapOf("text" to text)
        }
        if (i?.action != Intent.ACTION_VIEW) return null
        val uri = i.data ?: return null
        val name = displayName(uri)
        val mime = i.type ?: contentResolver.getType(uri) ?: ""
        val video = mime.startsWith("video") || name.substringAfterLast('.').lowercase() in videoExt
        val path = if (uri.scheme == "file") uri.path else uri.toString()
        return mapOf("path" to path, "title" to name, "video" to video)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        viewData(intent)?.let { send("open", it) }
        intent.action = null
    }

    // ---------- audio ----------
    private fun focus() {
        if (hasFocus || mix) return
        val code = if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
                .setOnAudioFocusChangeListener(focusListener).build()
            focusRequest = request
            audio.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN)
        }
        hasFocus = code == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun dropFocus() {
        if (!hasFocus) return
        if (Build.VERSION.SDK_INT >= 26) {
            focusRequest?.let { audio.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            audio.abandonAudioFocus(focusListener)
        }
        hasFocus = false
    }

    // ---------- crash report ----------
    private fun recordCrashes() {
        if (crashHandlerSet) return
        crashHandlerSet = true
        val file = File(filesDir, "crash.txt")
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                file.writeText("${java.util.Date()}\n${error.stackTraceToString().take(6000)}")
            } catch (e: Throwable) {
                // Nothing can be done while already crashing.
            }
            previous?.uncaughtException(thread, error)
        }
    }

    /** A marker file that exists only while risky work runs; if it is found at start-up, the app died during that work. */
    private fun guard(name: String, on: Boolean) {
        try {
            val file = File(filesDir, "guard.$name")
            if (on) file.writeText("1") else file.delete()
        } catch (e: Exception) {
            // Only a safety aid.
        }
    }

    /** Remembers the last things the app did, so a crash report can say what happened just before. */
    private fun trail(line: String) {
        try {
            val file = File(filesDir, "trail.txt")
            val old = if (file.exists()) file.readLines().takeLast(90) else emptyList()
            val time = java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US).format(java.util.Date())
            file.writeText((old + "$time $line").joinToString("\n"))
        } catch (e: Exception) {
            // Only a diagnostic aid.
        }
    }

    /** The app's own log lines about aborts and the player, if the phone lets the app read them. */
    private fun systemLog(): String {
        return try {
            val process = ProcessBuilder("logcat", "-d", "-b", "main,crash", "-t", "1500").redirectErrorStream(true).start()
            val keep = Regex("(?i)abort|fatal signal|backtrace|#\\d\\d pc|libmpv|libmedia_kit|ffmpeg|mpv:|AudioTrack|signal 6")
            val lines = process.inputStream.bufferedReader().readLines().filter { keep.containsMatchIn(it) }
            process.destroy()
            lines.takeLast(40).joinToString("\n")
        } catch (e: Exception) {
            ""
        }
    }

    /** Java crashes saved by the app, plus Android's own record of why it last closed. */
    private fun crashReport(): String {
        val out = StringBuilder("${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}\n")
        val file = File(filesDir, "crash.txt")
        if (file.exists()) out.append("\n").append(file.readText())
        val trail = File(filesDir, "trail.txt")
        if (trail.exists()) out.append("\nآخر الأحداث / Last actions:\n").append(trail.readText()).append("\n")
        val log = systemLog()
        if (log.isNotEmpty()) out.append("\nSystem log:\n").append(log).append("\n")
        if (Build.VERSION.SDK_INT >= 30) {
            val manager = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            for (exit in manager.getHistoricalProcessExitReasons(packageName, 0, 6)) {
                out.append("\n${java.util.Date(exit.timestamp)} reason=${exit.reason} status=${exit.status} ")
                    .append("memory=${exit.rss / 1024}MB ${exit.description ?: ""}")
            }
        }
        return out.toString()
    }

    private fun effects(call: MethodCall): Map<String, Any>? {
        return try {
            val e = eq ?: Equalizer(0, session).also { eq = it }
            val b = bass ?: BassBoost(0, session).also { bass = it }
            val l = loud ?: LoudnessEnhancer(session).also { loud = it }
            val on = call.argument<Boolean>("on") == true
            val range = e.bandLevelRange
            val gains = call.argument<List<Double>>("gains")
            val count = e.numberOfBands.toInt()
            if (gains != null && gains.size == count) {
                for (i in 0 until count) {
                    val level = (gains[i] * 100).toInt().coerceIn(range[0].toInt(), range[1].toInt())
                    e.setBandLevel(i.toShort(), level.toShort())
                }
            }
            val strength = call.argument<Int>("bass") ?: 0
            if (b.strengthSupported) b.setStrength(strength.toShort())
            val boost = call.argument<Int>("loud") ?: 0
            l.setTargetGain(boost)
            e.enabled = on
            b.enabled = on && strength > 0
            l.enabled = on && boost > 0
            mapOf(
                "freqs" to (0 until count).map { e.getCenterFreq(it.toShort()) / 1000 },
                "min" to range[0] / 100.0,
                "max" to range[1] / 100.0
            )
        } catch (ex: Exception) {
            null
        }
    }

    // ---------- picture in picture ----------
    private fun pipParams(): PictureInPictureParams {
        val ratio = (videoW.toDouble() / maxOf(1, videoH)).coerceIn(0.42, 2.38)
        fun button(icon: Int, name: String) = RemoteAction(
            Icon.createWithResource(this, icon), name, name, PlaybackService.action(this, name)
        )
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
            .setActions(
                listOf(
                    button(android.R.drawable.ic_media_previous, "prev"),
                    if (playing) button(android.R.drawable.ic_media_pause, "pause")
                    else button(android.R.drawable.ic_media_play, "play"),
                    button(android.R.drawable.ic_media_next, "next")
                )
            )
        return builder.build()
    }

    private fun pipSupported() = Build.VERSION.SDK_INT >= 26 &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** The user (or the phone maker) can switch the floating window off per app. */
    @Suppress("DEPRECATION")
    private fun pipAllowed(): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = ops.checkOpNoThrow(AppOpsManager.OPSTR_PICTURE_IN_PICTURE, Process.myUid(), packageName)
        return mode == AppOpsManager.MODE_ALLOWED || mode == AppOpsManager.MODE_DEFAULT
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < 26 || !pipSupported() || !pipAllowed()) return false
        return try {
            enterPictureInPictureMode(pipParams())
        } catch (e: Exception) {
            // Some phones reject the buttons or the shape; a plain window still works.
            try {
                enterPictureInPictureMode(PictureInPictureParams.Builder().build())
            } catch (again: Exception) {
                false
            }
        }
    }

    private fun openPipSettings() {
        try {
            startActivity(Intent("android.settings.PICTURE_IN_PICTURE_SETTINGS", Uri.parse("package:$packageName")))
        } catch (e: Exception) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
        }
    }

    // Called when the user presses Home or swipes away: more reliable across phones than auto-enter.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (videoActive && playing) enterPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        send("pipChanged", isInPictureInPictureMode)
    }

    override fun onStop() {
        // Video without a visible window pauses; music and audio-only mode keep playing.
        if (videoActive) send("pause")
        super.onStop()
    }

    @Suppress("DEPRECATION")
    override fun onBackPressed() {
        send("focusLog", "back pressed (system)")
        super.onBackPressed()
    }

    override fun onDestroy() {
        send("focusLog", "window closed: finishing=$isFinishing playing=$playing")
        orientation?.disable()
        if (isFinishing && !playing) {
            // Nothing is playing and the window is gone: release everything.
            PlaybackService.stop()
            if (Build.VERSION.SDK_INT >= 26) focusRequest?.let { audio.abandonAudioFocusRequest(it) }
            hasFocus = false
            eq?.release()
            bass?.release()
            loud?.release()
            eq = null
            bass = null
            loud = null
            PlayerWidget.publish(applicationContext, null, null, null, false, false)
            super.onDestroy()
            // The sound engine is released first and only then the screen engine is destroyed. Destroying
            // the screen engine alone left the sound engine calling into code that no longer existed,
            // which crashed the next start.
            val oldChannel = channel
            val oldEngine = engine
            channel = null
            engine = null
            pluginsReady = false
            var done = false
            val finish = Runnable {
                if (!done) {
                    done = true
                    oldChannel?.setMethodCallHandler(null)
                    oldEngine?.destroy()
                }
            }
            if (oldChannel == null) {
                finish.run()
            } else {
                oldChannel.invokeMethod("shutdown", null, object : MethodChannel.Result {
                    override fun success(result: Any?) = finish.run()
                    override fun error(code: String, message: String?, details: Any?) = finish.run()
                    override fun notImplemented() = finish.run()
                })
                ui.postDelayed(finish, 2500)
            }
        } else {
            super.onDestroy()
        }
    }
}
