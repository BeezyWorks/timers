package com.beezyworks.timers.watch

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.edit
import com.beezyworks.timers.shared.Net
import com.beezyworks.timers.shared.json

/**
 * Debug builds, from adb, for a watch without a phone: `--es board '{…}'` is a list of timers as the phone would send it,
 * `--es own ID` says one was started here, `--es server http://10.0.2.2:8798 --es token ari` signs in.
 */
class DebugReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    intent.getStringExtra("server")?.let { Net.timers = it; app.prefs.edit { putString("server", it) } }
    intent.getStringExtra("token")?.let { WatchServer.token = it }
    intent.getStringExtra("own")?.let(WristAlarm::own)
    intent.getStringExtra("board")?.let { Model.take(json.decodeFromString(it)) }
  }
}
