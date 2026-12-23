package com.beezyworks.timers

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.os.UserManager
import androidx.core.content.edit
import com.beezyworks.timers.shared.Net
import kotlinx.coroutines.MainScope

lateinit var app: TimersApp private set

/** Work that outlives any screen. On the main thread, where the store and the account live. */
val scope = MainScope()

class TimersApp : Application() {
  /**
   * What is kept here can be read before the phone's first unlock, so timers still ring after it restarts by itself in the
   * night. The sign-in isn't kept here.
   */
  lateinit var device: Context private set
  lateinit var prefs: SharedPreferences private set
  /** The app is on screen, so it needs no notification about what it already shows. */
  var visible = false

  val isUnlocked get() = getSystemService(UserManager::class.java).isUserUnlocked

  override fun onCreate() {
    super.onCreate()
    app = this
    device = createDeviceProtectedStorageContext()
    prefs = device.getSharedPreferences("timers", MODE_PRIVATE)
    if (BuildConfig.DEBUG) {
      prefs.getString("server", null)?.let { Net.timers = it }
      prefs.getString("accounts", null)?.let { Net.accounts = it }
    }
    Notes.makeChannels()
    AlarmBook.begin()
  }
}

/** This phone, or this tablet. */
val kind get() = if (app.resources.configuration.smallestScreenWidthDp >= 600) "tablet" else "phone"

/** A random id, made once. */
fun lastingId(name: String): String = app.prefs.getString(name, null)
  ?: com.beezyworks.timers.shared.newId().also { app.prefs.edit { putString(name, it) } }
