package com.beezyworks.timers

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.core.content.edit
import kotlinx.coroutines.launch
import kotlin.system.exitProcess

/**
 * Debug builds, from adb: `am broadcast -n com.beezyworks.timers/.DebugReceiver` with `--es server http://10.0.2.2:8798
 * --es accounts http://10.0.2.2:8799` to use a server on this computer, or `--es title … --es body … --es timer '{…}'` for
 * what a push would bring. `--es ask '{"what":"START",…}'` is what the watch would ask, and the answer is in the log.
 */
class DebugReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val extras = intent.extras?.let { all -> all.keySet().associateWith { all.getString(it) ?: "" } } ?: return
    if ("server" in extras) {
      app.prefs.edit(commit = true) { putString("server", extras["server"]); putString("accounts", extras["accounts"]) }
      exitProcess(0)
    }
    val pending = goAsync()
    scope.launch { try {
      extras["ask"]?.let { Log.i("Timers", "answer " + WatchLink.answer(it.toByteArray()).decodeToString()) } ?: Push.take(extras)
    } finally { pending.finish() } }
  }
}
