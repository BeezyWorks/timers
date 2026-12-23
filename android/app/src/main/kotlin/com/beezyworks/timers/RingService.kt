package com.beezyworks.timers

import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.beezyworks.timers.shared.Entry
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Ringer
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Rings for as long as anything in the `AlarmBook` is ringing. */
class RingService : Service() {
  private val ringer by lazy { Ringer(this) }
  private var following: Job? = null
  private var last = 0
  private var first: String? = null
  private var more = emptySet<String>()

  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
    last = id
    show(AlarmBook.ringing.value)
    if (following == null) following = scope.launch {
      launch { while (true) { delay(MINUTE); AlarmBook.giveUp() } }
      AlarmBook.ringing.collect { list ->
        show(list)
        if (list.isEmpty()) stopSelf(last) else ringer.start(AlarmBook.vibrateOnly)
      }
    }
    return START_STICKY
  }

  private fun show(list: List<Entry>) {
    val next = list.firstOrNull()
    // Even with nothing left to ring, Android insists on seeing a notification once it has started this.
    ServiceCompat.startForeground(this, Notes.RING_ID, next?.let { Notes.ringing(it, again = it.wish.id != first) } ?: Notes.placeholder(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
    val rest = list.drop(1)
    for (id in more - rest.map { it.wish.id }.toSet()) Notes.clearMoreRinging(id)
    rest.forEach(Notes::moreRinging)
    more = rest.map { it.wish.id }.toSet()
    first = next?.wish?.id
    if (next == null) {
      ringer.stop()
      ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
    }
  }

  override fun onDestroy() {
    following?.cancel()
    ringer.stop()
    more.forEach(Notes::clearMoreRinging)
  }

  companion object {
    fun start() {
      try { ContextCompat.startForegroundService(app, Intent(app, RingService::class.java)) } catch (e: IllegalStateException) {
        Log.e("Timers", "not allowed to ring", e)
        AlarmBook.ringing.value.forEach(Notes::ringingAlone)
      }
    }
  }
}
