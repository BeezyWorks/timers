package com.beezyworks.timers

import androidx.core.content.edit
import com.android.installreferrer.api.InstallReferrerClient
import com.android.installreferrer.api.InstallReferrerStateListener

/**
 * Someone without the app opened a timer's link, and got the app from there. Google Play remembers which link it was, so
 * the first time the app runs it asks about that timer.
 */
object Referrer {
  fun look() {
    if (app.prefs.getBoolean("referred", false)) return
    val client = InstallReferrerClient.newBuilder(app).build()
    try {
      client.startConnection(object : InstallReferrerStateListener {
        override fun onInstallReferrerSetupFinished(code: Int) {
          if (code == InstallReferrerClient.InstallReferrerResponse.OK) runCatching {
            val link = client.installReferrer.installReferrer.split("&").firstOrNull { it.startsWith("t=") }?.drop(2)?.let(::cleanCode)
            if (link != null) TimerStore.openedLink = link
          }
          if (code != InstallReferrerClient.InstallReferrerResponse.SERVICE_UNAVAILABLE) app.prefs.edit { putBoolean("referred", true) }
          runCatching { client.endConnection() }
        }
        override fun onInstallReferrerServiceDisconnected() {}
      })
    } catch (e: SecurityException) { /* No Google Play here. */ }
  }
}
