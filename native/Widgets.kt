package com.ziadelmasri.playerze

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews

/** Home screen widgets. "flex" picks the best shape for whatever size the user drags it to. */
open class PlayerWidget(private val kind: String) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { render(context, manager, it, kind) }
    }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) {
        render(context, manager, id, kind)
    }

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (!action.startsWith("pz.")) {
            super.onReceive(context, intent)
        } else if (MainActivity.channel != null) {
            MainActivity.send(action.removePrefix("pz."))
        } else {
            // The app was closed: redraw so the next tap opens it.
            publish(context, null, null, null, false, false)
        }
    }

    companion object {
        private var last = ""

        private fun providers() = listOf(
            WidgetFlex::class.java to "flex", WidgetSquare::class.java to "square",
            WidgetBar::class.java to "bar", WidgetCard::class.java to "card", WidgetMini::class.java to "mini"
        )

        private fun prefs(context: Context) = context.getSharedPreferences("widget", Context.MODE_PRIVATE)

        private fun redraw(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            for ((type, kind) in providers()) {
                manager.getAppWidgetIds(ComponentName(context, type)).forEach { render(context, manager, it, kind) }
            }
        }

        /** Null texts keep what was shown before. */
        fun publish(context: Context, title: String?, artist: String?, art: String?, playing: Boolean, active: Boolean) {
            val key = "$title|$artist|$art|$playing|$active"
            if (key == last) return
            last = key
            val edit = prefs(context).edit()
            if (title != null) edit.putString("title", title).putString("artist", artist).putString("art", art)
            edit.putBoolean("playing", playing).putBoolean("active", active).apply()
            redraw(context)
        }

        private fun clock(ms: Long): String {
            val total = (ms / 1000).coerceAtLeast(0)
            return "${total / 60}:${(total % 60).toString().padStart(2, '0')}"
        }

        /** Remembers where the song is and, if a mini player is on screen, moves only its bar. */
        fun progress(context: Context, positionMs: Long, durationMs: Long) {
            prefs(context).edit().putLong("pos", positionMs).putLong("dur", durationMs).apply()
            try {
                val manager = AppWidgetManager.getInstance(context)
                val data = prefs(context)
                // Every widget currently drawn with the player layout: the mini ones, and wide flexible ones.
                val ids = (manager.getAppWidgetIds(ComponentName(context, WidgetMini::class.java)).toList() +
                    manager.getAppWidgetIds(ComponentName(context, WidgetFlex::class.java))
                        .filter { data.getBoolean("player_$it", false) }).toIntArray()
                if (ids.isEmpty()) return
                val views = RemoteViews(context.packageName, R.layout.w_mini)
                fill(views, positionMs, durationMs)
                manager.partiallyUpdateAppWidget(ids, views)
            } catch (e: Throwable) {
                // A widget must never take the player down with it.
            }
        }

        /** A new synced lyric line: only the two text lines of the widgets change, nothing is redrawn. */
        fun lyric(context: Context, line: String) {
            val data = prefs(context)
            if (data.getString("lyric", "") == line) return
            data.edit().putString("lyric", line).apply()
            if (!data.getBoolean("lyricOn", true)) return
            try {
                val manager = AppWidgetManager.getInstance(context)
                val title = data.getString("title", null) ?: "Playerze"
                val artist = data.getString("artist", null) ?: ""
                val views = RemoteViews(context.packageName, R.layout.w_mini)
                views.setTextViewText(R.id.w_title, if (line.isNotEmpty()) line else title)
                views.setTextViewText(R.id.w_artist, if (line.isNotEmpty() && artist.isNotEmpty()) "$title • $artist" else if (line.isNotEmpty()) title else artist)
                for ((type, _) in providers()) {
                    val ids = manager.getAppWidgetIds(ComponentName(context, type))
                    if (ids.isNotEmpty()) manager.partiallyUpdateAppWidget(ids, views)
                }
            } catch (e: Throwable) {
                // A widget must never take the player down with it.
            }
        }

        private fun fill(views: RemoteViews, positionMs: Long, durationMs: Long) {
            val max = 1000
            val value = if (durationMs > 0) (positionMs * max / durationMs).toInt().coerceIn(0, max) else 0
            views.setProgressBar(R.id.w_progress, max, value, false)
            views.setTextViewText(R.id.w_pos, clock(positionMs))
            views.setTextViewText(R.id.w_dur, if (durationMs > 0) clock(durationMs) else "")
        }

        fun style(
            context: Context, mode: String, c1: Int, c2: Int, image: String, opacity: Float,
            look: String, glass: Float, tint: Boolean, lyricOn: Boolean, flexShape: String
        ) {
            prefs(context).edit().putString("mode", mode).putInt("c1", c1).putInt("c2", c2)
                .putString("image", image).putFloat("opacity", opacity)
                .putString("look", look).putFloat("glass", glass).putBoolean("tint", tint).putBoolean("lyricOn", lyricOn)
                .putString("flexShape", flexShape).apply()
            redraw(context)
        }

        /** Asks the launcher to place a widget. False when the launcher cannot do that. */
        fun pin(context: Context, kind: String): Boolean {
            if (Build.VERSION.SDK_INT < 26) return false
            val manager = AppWidgetManager.getInstance(context)
            if (!manager.isRequestPinAppWidgetSupported) return false
            val type = providers().firstOrNull { it.second == kind }?.first ?: return false
            return manager.requestPinAppWidget(ComponentName(context, type), null, null)
        }

        private fun render(context: Context, manager: AppWidgetManager, id: Int, kind: String) {
            try {
                draw(context, manager, id, kind)
            } catch (e: Throwable) {
                // A widget must never take the player down with it.
            }
        }

        private fun draw(context: Context, manager: AppWidgetManager, id: Int, kind: String) {
            val options = manager.getAppWidgetOptions(id)
            var w = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH)
            var h = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
            if (w <= 0) w = if (kind == "square") 150 else if (kind == "mini") 175 else 300
            if (h <= 0) h = if (kind == "bar") 70 else if (kind == "mini") 175 else 150
            var shape = when (kind) {
                "square" -> "full"
                "flex" -> if (h < 100) "bar" else if (w < h * 1.6f) "full" else "card"
                else -> kind
            }
            val data = prefs(context)
            // A glass widget keeps the cover as a picture of its own instead of using it as the background.
            if (data.getString("look", "solid") == "glass" && shape == "full") shape = "mini"
            // Wide (not short) flexible widget only: the player look by default, or the card look.
            if (kind == "flex" && shape == "card" && data.getString("flexShape", "player") != "card") shape = "mini"
            // The mini player is a square at every size: the biggest square that fits, centred.
            var gapX = 0
            var gapY = 0
            if (kind == "mini") {
                val square = minOf(w, h)
                gapX = (w - square) / 2
                gapY = (h - square) / 2
                w = square
                h = square
            }
            val compact = shape == "mini" && h < (if (kind == "mini") 165 else 140)
            val layout = when (shape) {
                "full" -> R.layout.w_full
                "bar" -> R.layout.w_bar
                "mini" -> if (compact) (if (kind == "mini") R.layout.w_mini_s else R.layout.w_mini_f) else R.layout.w_mini
                else -> R.layout.w_card
            }

            val playing = data.getBoolean("playing", false)
            val active = data.getBoolean("active", false) && MainActivity.channel != null
            val cover = data.getString("art", null)?.let { load(it, 500) }
            val custom = data.getString("image", "")?.takeIf { it.isNotEmpty() }?.let { load(it, 700) }

            val views = RemoteViews(context.packageName, layout)
            val bg = background(context, w, h, cover, custom, shape == "full")
            if (shape == "mini") {
                // The cover is drawn into the background, so its size follows the widget's size exactly.
                val k0 = minOf(w / 175f, h / 175f).coerceIn(0.9f, 1.5f)
                val fixed = if (compact) (if (kind == "mini") 78.5f else 83f) else 86.5f + 35f * k0
                // Same proportions at every size, and never so tall that it reaches the text below it.
                val side = if (compact && kind == "mini") minOf(h - fixed, w * 0.30f).coerceIn(26f, 34f)
                else if (compact) minOf(h - fixed, w * 0.28f).coerceIn(26f, 32f)
                else if (kind == "mini") minOf(h - fixed - 10f, w * 0.30f).coerceIn(30f, 90f)
                else minOf(h - fixed - 10f, w * 0.25f).coerceIn(30f, 50f)
                val px = bg.width / w.toFloat()
                val pad = (if (compact) (if (kind == "mini") 8f else 9f) else 12f) * px
                val box = RectF(pad, pad, pad + side * px, pad + side * px)
                Canvas(bg).drawBitmap(artwork(cover), null, box, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
            }
            views.setImageViewBitmap(R.id.w_bg, bg)
            if (kind == "mini") {
                // Always set, also to zero: a resized widget may reuse the views it already has.
                val density = context.resources.displayMetrics.density
                val x = (gapX * density).toInt()
                val y = (gapY * density).toInt()
                views.setViewPadding(R.id.w_root, x, y, x, y)
            }
            if (kind == "flex") {
                data.edit().putBoolean("player_$id", shape == "mini").apply()
            }
            if (shape != "full" && shape != "mini") views.setImageViewBitmap(R.id.w_art, artwork(cover))
            val lyric = data.getString("lyric", "") ?: ""
            val songTitle = data.getString("title", null) ?: "Playerze"
            if (data.getBoolean("lyricOn", true) && lyric.isNotEmpty()) {
                views.setTextViewText(R.id.w_title, lyric)
                val who = data.getString("artist", null) ?: ""
                views.setTextViewText(R.id.w_artist, if (who.isNotEmpty()) "$songTitle • $who" else songTitle)
            } else {
                views.setTextViewText(R.id.w_title, songTitle)
                views.setTextViewText(R.id.w_artist, data.getString("artist", null) ?: "")
            }
            if (shape == "mini") {
                views.setImageViewResource(R.id.w_play, if (playing) R.drawable.w_pause_c else R.drawable.w_play_c)
                fill(views, data.getLong("pos", 0L), data.getLong("dur", 0L))
                // Bigger widget, bigger writing; a smaller one drops the extra lines.
                if (!compact) {
                    val k = minOf(w / 175f, h / 175f).coerceIn(0.9f, 1.5f)
                    views.setTextViewTextSize(R.id.w_title, TypedValue.COMPLEX_UNIT_SP, 16f * k)
                    views.setTextViewTextSize(R.id.w_artist, TypedValue.COMPLEX_UNIT_SP, 12f * k)
                }
            } else {
                views.setImageViewResource(R.id.w_play, if (playing) R.drawable.w_pause else R.drawable.w_play)
            }
            if (shape == "bar") {
                views.setViewVisibility(R.id.w_prev, if (w < 220) View.GONE else View.VISIBLE)
                views.setViewVisibility(R.id.w_art, if (w < 170) View.GONE else View.VISIBLE)
            }
            if (shape == "full") views.setViewVisibility(R.id.w_artist, if (h < 150) View.GONE else View.VISIBLE)

            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)!!
            val open = PendingIntent.getActivity(context, 0, launch, PendingIntent.FLAG_IMMUTABLE)
            fun button(view: Int, name: String) {
                val intent = if (!active) open else PendingIntent.getBroadcast(
                    context, name.hashCode(),
                    Intent(context, WidgetFlex::class.java).setAction("pz.$name"),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                )
                views.setOnClickPendingIntent(view, intent)
            }
            button(R.id.w_prev, "prev")
            button(R.id.w_play, if (playing) "pause" else "play")
            button(R.id.w_next, "next")
            views.setOnClickPendingIntent(R.id.w_root, open)
            manager.updateAppWidget(id, views)
        }

        private fun load(path: String, size: Int): Bitmap? {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, options)
            var sample = 1
            while (maxOf(options.outWidth, options.outHeight) / (sample * 2) >= size) sample *= 2
            options.inJustDecodeBounds = false
            options.inSampleSize = sample
            return BitmapFactory.decodeFile(path, options)
        }

        private fun mix(a: Int, b: Int, t: Float) = Color.rgb(
            (Color.red(a) * (1 - t) + Color.red(b) * t).toInt(),
            (Color.green(a) * (1 - t) + Color.green(b) * t).toInt(),
            (Color.blue(a) * (1 - t) + Color.blue(b) * t).toInt()
        )

        private fun alpha(color: Int, a: Int) = Color.argb(a, Color.red(color), Color.green(color), Color.blue(color))

        /** Fills the rounded shape with a picture, cropped from its centre. */
        private fun cropShader(picture: Bitmap, w: Int, h: Int): BitmapShader {
            val scale = maxOf(w.toFloat() / picture.width, h.toFloat() / picture.height)
            val shader = BitmapShader(picture, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
            shader.setLocalMatrix(Matrix().apply {
                setScale(scale, scale)
                postTranslate((w - picture.width * scale) / 2f, (h - picture.height * scale) / 2f)
            })
            return shader
        }

        private fun background(
            context: Context, wDp: Int, hDp: Int, cover: Bitmap?, custom: Bitmap?, full: Boolean
        ): Bitmap {
            val data = prefs(context)
            val mode = data.getString("mode", "cover")
            var first = data.getInt("c1", Color.rgb(41, 197, 246))
            var second = data.getInt("c2", Color.rgb(240, 64, 158))
            if (cover != null && mode != "theme") {
                // A one pixel copy of the cover is its average color: a black poster gives a black widget.
                val average = Bitmap.createScaledBitmap(cover, 1, 1, true).getPixel(0, 0)
                if (mode == "cover") {
                    first = average
                    second = average
                } else {
                    first = mix(first, average, 0.55f)
                    second = mix(second, average, 0.55f)
                }
            }
            val scale = minOf(2f, 600f / maxOf(wDp, hDp, 1))
            val w = maxOf(1, (wDp * scale).toInt())
            val h = maxOf(1, (hDp * scale).toInt())
            val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val rect = RectF(1f, 1f, w - 1f, h - 1f)
            val radius = (if (data.getString("look", "solid") == "glass") 30f else 26f) * scale
            val solid = (data.getFloat("opacity", 1f).coerceIn(0.3f, 1f) * 255).toInt()
            val dark1 = mix(first, Color.BLACK, 0.4f)
            val dark2 = mix(second, Color.BLACK, 0.78f)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val picture = custom ?: if (full) cover else null
            if (data.getString("look", "solid") == "glass") {
                val clear = !data.getBoolean("tint", true)
                val neutral = Color.rgb(44, 48, 58)
                drawGlass(
                    canvas, paint, rect, radius, scale, w, h,
                    if (clear) neutral else first, if (clear) neutral else second,
                    if (clear) null else picture, data.getFloat("glass", 0.6f)
                )
                return bitmap
            }
            if (picture != null) {
                paint.shader = cropShader(picture, w, h)
                paint.alpha = solid
                canvas.drawRoundRect(rect, radius, radius, paint)
                paint.alpha = 255
                // Shade the picture so the text stays readable.
                paint.shader = LinearGradient(
                    0f, 0f, 0f, h.toFloat(),
                    intArrayOf(alpha(dark2, if (full) 0 else 120), alpha(dark2, if (full) 40 else 150), alpha(dark2, 235)),
                    floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP
                )
                canvas.drawRoundRect(rect, radius, radius, paint)
            } else {
                paint.shader = LinearGradient(
                    0f, 0f, w.toFloat(), h.toFloat(), alpha(dark1, solid), alpha(dark2, solid), Shader.TileMode.CLAMP
                )
                canvas.drawRoundRect(rect, radius, radius, paint)
                if (full) {
                    paint.shader = null
                    paint.color = 0x55FFFFFF
                    val cx = w / 2f
                    val cy = h * 0.34f
                    val r = minOf(w, h) * 0.13f
                    canvas.drawPath(Path().apply {
                        moveTo(cx - r * 0.7f, cy - r)
                        lineTo(cx + r, cy)
                        lineTo(cx - r * 0.7f, cy + r)
                        close()
                    }, paint)
                }
            }
            paint.shader = LinearGradient(0f, 0f, 0f, h * 0.5f, 0x2AFFFFFF, 0x00FFFFFF, Shader.TileMode.CLAMP)
            canvas.drawRoundRect(rect, radius, radius, paint)
            paint.shader = null
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 2f
            paint.color = 0x44FFFFFF
            canvas.drawRoundRect(rect, radius, radius, paint)
            return bitmap
        }

        /**
         * "Liquid glass": a see-through tinted pane with a bright edge, a soft light on the corner
         * and a faint glow opposite to it. [glass] 0 is nearly solid, 1 is the clearest.
         * (A widget cannot blur the wallpaper behind it, so the glass is drawn, not filtered.)
         */
        private fun drawGlass(
            canvas: Canvas, paint: Paint, rect: RectF, radius: Float, scale: Float, w: Int, h: Int,
            first: Int, second: Int, picture: Bitmap?, glassValue: Float
        ) {
            val g = glassValue.coerceIn(0f, 1f)
            val far = maxOf(w, h).toFloat()
            val fill = (225 - 170 * g).toInt()
            val top = mix(mix(first, Color.BLACK, 0.30f), Color.WHITE, 0.10f)
            val bottom = mix(second, Color.BLACK, 0.55f)
            if (picture != null) {
                paint.shader = cropShader(picture, w, h)
                paint.alpha = (255 * (1f - 0.55f * g)).toInt()
                canvas.drawRoundRect(rect, radius, radius, paint)
                paint.alpha = 255
            }
            val body = if (picture != null) fill / 2 else fill
            paint.shader = LinearGradient(0f, 0f, w.toFloat(), h.toFloat(), alpha(top, body), alpha(bottom, body), Shader.TileMode.CLAMP)
            canvas.drawRoundRect(rect, radius, radius, paint)
            // Light from the upper corner.
            paint.shader = RadialGradient(
                w * 0.22f, -h * 0.05f, far * 0.85f,
                intArrayOf(alpha(Color.WHITE, (40 + 80 * g).toInt()), alpha(Color.WHITE, 0)), null, Shader.TileMode.CLAMP
            )
            canvas.drawRoundRect(rect, radius, radius, paint)
            // Soft glow in the opposite corner, like light bent through the glass.
            paint.shader = RadialGradient(
                w * 0.95f, h * 1.05f, far * 0.7f,
                intArrayOf(alpha(mix(second, Color.WHITE, 0.5f), (25 + 45 * g).toInt()), alpha(Color.WHITE, 0)),
                null, Shader.TileMode.CLAMP
            )
            canvas.drawRoundRect(rect, radius, radius, paint)
            // Thin bright rim, strongest at the lit corner and fading away, plus a very faint inner line.
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = 1.2f * scale
            paint.shader = LinearGradient(
                0f, 0f, w.toFloat(), h.toFloat(),
                intArrayOf(alpha(Color.WHITE, 170), alpha(Color.WHITE, 16), alpha(Color.WHITE, 70)),
                floatArrayOf(0f, 0.55f, 1f), Shader.TileMode.CLAMP
            )
            canvas.drawRoundRect(rect, radius, radius, paint)
            paint.strokeWidth = 1f * scale
            paint.shader = LinearGradient(
                0f, 0f, 0f, h.toFloat(),
                intArrayOf(alpha(Color.WHITE, 40), alpha(Color.WHITE, 0), alpha(Color.BLACK, 28)),
                floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP
            )
            val inner = RectF(rect.left + 2.5f * scale, rect.top + 2.5f * scale, rect.right - 2.5f * scale, rect.bottom - 2.5f * scale)
            canvas.drawRoundRect(inner, radius - 2.5f * scale, radius - 2.5f * scale, paint)
            paint.shader = null
            paint.style = Paint.Style.FILL
        }

        private fun artwork(cover: Bitmap?): Bitmap {
            val size = 240
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val rect = RectF(0f, 0f, size.toFloat(), size.toFloat())
            if (cover != null) {
                paint.shader = cropShader(cover, size, size)
                canvas.drawRoundRect(rect, 48f, 48f, paint)
            } else {
                paint.shader = LinearGradient(
                    0f, 0f, 240f, 240f, Color.rgb(41, 197, 246), Color.rgb(240, 64, 158), Shader.TileMode.CLAMP
                )
                canvas.drawRoundRect(rect, 48f, 48f, paint)
                paint.shader = null
                paint.color = Color.WHITE
                canvas.drawPath(Path().apply {
                    moveTo(92f, 70f)
                    lineTo(176f, 120f)
                    lineTo(92f, 170f)
                    close()
                }, paint)
            }
            return bitmap
        }
    }
}

class WidgetFlex : PlayerWidget("flex")
class WidgetSquare : PlayerWidget("square")
class WidgetBar : PlayerWidget("bar")
class WidgetCard : PlayerWidget("card")
class WidgetMini : PlayerWidget("mini")
