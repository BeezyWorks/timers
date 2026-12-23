package com.beezyworks.timers.watch

import android.app.Application
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.SharedPreferences
import com.beezyworks.timers.shared.Net
import kotlinx.coroutines.MainScope

lateinit var app: WatchApp private set

/** Work that outlives any screen, on the main thread. */
val scope = MainScope()

class WatchApp : Application() {
  /** Readable before the watch is first unlocked, so a timer still rings after a restart. The sign-in isn't kept here. */
  lateinit var prefs: SharedPreferences private set

  override fun onCreate() {
    super.onCreate()
    app = this
    prefs = createDeviceProtectedStorageContext().getSharedPreferences("timers", MODE_PRIVATE)
    if (BuildConfig.DEBUG) prefs.getString("server", null)?.let { Net.timers = it }
    getSystemService(NotificationManager::class.java).createNotificationChannels(listOf(
      // The service buzzes and rings by itself.
      NotificationChannel(RINGING, "Ringing timers", NotificationManager.IMPORTANCE_HIGH).apply { setSound(null, null); enableVibration(false); setBypassDnd(true) },
      NotificationChannel(SOON, "About to ring", NotificationManager.IMPORTANCE_LOW)))
    WristAlarm.arrange()
  }

  companion object {
    const val RINGING = "ringing"
    const val SOON = "soon"
  }
}
