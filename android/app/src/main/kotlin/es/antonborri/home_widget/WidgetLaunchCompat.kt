package es.antonborri.home_widget

import android.app.ActivityOptions
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.glance.ExperimentalGlanceApi
import androidx.glance.action.Action
import androidx.glance.action.actionParametersOf
import androidx.glance.appwidget.action.actionStartActivity as glanceStartActivity
import com.freesoftware.mawaqit.MainActivity

/**
 * Overload selected by the generated Glance card's
 * `actionStartActivity<MainActivity>(context, uri)` call.
 *
 * The generic overload bundled with home_widget drops the ActivityOptions that
 * Android 14+ needs when a launcher starts us from a widget while no activity is
 * in the foreground; the tap is then refused and the user sees the launch
 * window's blank background. This overload is more specific (MainActivity and
 * a non-null Uri), so it wins for the generated call while the plugin's own
 * callers keep using its original function. Glance forwards these options to
 * the PendingIntent it builds for the click.
 */
@OptIn(ExperimentalGlanceApi::class)
inline fun <reified T : MainActivity> actionStartActivity(
    context: Context,
    uri: Uri,
): Action {
    val options = ActivityOptions.makeBasic()
    if (Build.VERSION.SDK_INT >= 35) {
        options.setPendingIntentCreatorBackgroundActivityStartMode(
            ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED,
        )
    } else if (Build.VERSION.SDK_INT >= 34) {
        @Suppress("DEPRECATION")
        options.pendingIntentBackgroundActivityStartMode =
            ActivityOptions.MODE_BACKGROUND_ACTIVITY_START_ALLOWED
    }
    // Keep the plugin's LAUNCH action and the tab URI: the Dart side reads both
    // to recognise a widget tap and choose the landing route.
    val intent = Intent(context, T::class.java).apply {
        data = uri
        action = HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION
    }
    return glanceStartActivity(intent, actionParametersOf(), options.toBundle())
}
