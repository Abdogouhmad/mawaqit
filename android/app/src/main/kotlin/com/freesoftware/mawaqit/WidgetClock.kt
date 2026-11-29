package com.freesoftware.mawaqit

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.util.Log
import org.json.JSONObject

private const val TAG = "WidgetClock"

/**
 * Keeps the launcher widget honest when the app itself is not running.
 *
 * Glance re-renders from pre-formatted strings, and Android only asks for a
 * re-render every 30 minutes (less under Doze). A countdown written once at app
 * launch therefore sits still for half an hour, and the five-dot sequence keeps
 * highlighting a prayer that already passed. This is the small native clock
 * that closes that gap: once a minute it recomputes the visible strings from the
 * raw schedule Flutter wrote into the home-widget preferences, then broadcasts
 * a normal APPWIDGET_UPDATE so the generated Glance tree repaints.
 *
 * Nothing here computes prayer times — that stays on the Dart side, which owns
 * the location, the calculation method and the locale. The native side only
 * walks the already-resolved occurrence list and formats a duration.
 */
object WidgetClock {
    const val ACTION_TICK = "com.mawaqit.widget.CLOCK_TICK"

    private const val PREFS = "HomeWidgetPreferences"
    private const val PREFIX = "home_widget.PrayerWidget"
    private const val REQUEST_CODE = 9317
    private const val INTERVAL_MS = 60_000L
    private val PRAYER_KEYS = listOf("fajr", "dhuhr", "asr", "maghrib", "isha")

    /** (Re-)arms the minute tick. Cheap and idempotent; safe to call often. */
    fun schedule(context: Context) {
        val intent = Intent(context, WidgetClockReceiver::class.java).apply {
            action = ACTION_TICK
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        // Inexact on purpose: a minute of drift is invisible in a countdown,
        // while an exact alarm would need a special permission we do not want
        // just to keep a launcher card up to date.
        alarms.setInexactRepeating(
            AlarmManager.RTC,
            System.currentTimeMillis() + INTERVAL_MS,
            INTERVAL_MS,
            pending,
        )
    }

    /** Recomputes the displayed snapshot and asks the launcher to repaint. */
    fun refresh(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val rawTimes = prefs.getString("$PREFIX.prayerTimes", "") ?: ""
        if (rawTimes.isBlank()) return
        val times = rawTimes.split(';').mapNotNull { it.toLongOrNull() }
        if (times.size < 2) return

        val names = (prefs.getString("$PREFIX.prayerNames", "") ?: "").split(';')
        val timeLabels =
            (prefs.getString("$PREFIX.clockTimeLabels", "") ?: "").split(';')
        val hijriDates = (prefs.getString("$PREFIX.clockHijri", "") ?: "").split(';')
        val now = System.currentTimeMillis()
        var index = times.indexOfFirst { it > now }
        if (index == -1) index = times.lastIndex
        val remaining = (times[index] - now).coerceAtLeast(0L)

        val prefix = prefs.getString("$PREFIX.countdownPrefix", "in ") ?: "in "
        val units = try {
            JSONObject(prefs.getString("$PREFIX.countdownUnits", "{}") ?: "{}")
        } catch (_: Exception) {
            null
        }

        prefs.edit().apply {
            putString(
                "$PREFIX.nextPrayerName",
                names.getOrNull(index)
                    ?: prefs.getString("$PREFIX.nextPrayerName", "—"),
            )
            putString("$PREFIX.nextPrayerCountdown", prefix + format(remaining, units))
            putString("$PREFIX.nextPrayerAt", times[index].toString())
            // The fixed 2×2 card also shows an absolute time and a Hijri line.
            // Both move with the occurrence, so refresh them on the same tick
            // instead of leaving yesterday's values beside a fresh countdown.
            timeLabels.getOrNull(index)?.let {
                putString("$PREFIX.nextPrayerTime", it)
            }
            hijriDates.getOrNull(if (index >= PRAYER_KEYS.size) 1 else 0)?.let {
                putString("$PREFIX.hijriDate", it)
            }
            for (i in PRAYER_KEYS.indices) {
                val time = times.getOrNull(i) ?: 0L
                putBoolean("$PREFIX.${PRAYER_KEYS[i]}IsPast", time <= now)
                putBoolean("$PREFIX.${PRAYER_KEYS[i]}IsActive", index == i)
            }
        }.apply()

        val ids = AppWidgetManager.getInstance(context).getAppWidgetIds(
            ComponentName(context, PrayerWidgetHomeWidgetReceiver::class.java),
        )
        if (ids.isEmpty()) return
        val update = Intent(context, PrayerWidgetHomeWidgetReceiver::class.java).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        context.sendBroadcast(update)
    }

    /** Mirrors `TimeFormatter.longCountdown`, with the suffixes sent by Dart. */
    private fun format(millis: Long, units: JSONObject?): String {
        val minutesTotal = millis / 60_000L
        val hours = minutesTotal / 60L
        val minutes = minutesTotal % 60L
        val seconds = (millis / 1_000L) % 60L
        val h = units?.optString("h", "h") ?: "h"
        val m = units?.optString("m", "m") ?: "m"
        val s = units?.optString("s", "s") ?: "s"
        return when {
            hours > 0L && minutes > 0L -> "$hours$h $minutes$m"
            hours > 0L -> "$hours$h"
            minutes > 0L -> "$minutes$m"
            else -> "$seconds$s"
        }
    }
}

/** Receives the minute tick and the system clock/locale broadcasts. */
class WidgetClockReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val handled = when (intent.action) {
            WidgetClock.ACTION_TICK,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_DATE_CHANGED,
            Intent.ACTION_LOCALE_CHANGED,
            -> true

            else -> false
        }
        if (!handled) return
        try {
            WidgetClock.refresh(context)
        } catch (e: Exception) {
            Log.w(TAG, "Could not refresh the prayer widget clock: $e")
        }
    }
}
