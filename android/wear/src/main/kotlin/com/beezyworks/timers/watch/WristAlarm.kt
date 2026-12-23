package com.beezyworks.timers.watch

import android.app.AlarmManager
import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.IBinder
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import com.beezyworks.timers.shared.Alarms
import com.beezyworks.timers.shared.Ringer
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.json
import com.beezyworks.timers.shared.now
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlin.coroutines.resume

/**
 * Rings the timers started on this watch, and buzzes along with whatever the phone is ringing. The phone always has an
 * alarm too: on time until this has set its own, and a minute late after that. So whatever goes wrong here, the phone rings.
 */
object WristAlarm {
  /** An alarm set here, and whether the phone knows to hold back. */
  @Serializable data class Plan(val end: Long, val claimed: Boolean = false)

  /** It starts this long before the end, to check the watch is being worn. */
  const val EARLY = 10_000L
  private val alarms = app.getSystemService(AlarmManager::class.java)
  private var owned = read<List<String>>("owned") ?: emptyList()
    set(new) { field = new; app.prefs.edit { putString("owned", json.encodeToString(new)) } }
  /** By timer. Kept, since Android may close the app before the alarm. */
  private var plans = read<Map<String, Plan>>("plans") ?: emptyMap()
    set(new) { field = new; app.prefs.edit { putString("plans", json.encodeToString(new)) } }
  /** Stopped here, by the end time it had. */
  private var hushed by mutableStateOf(emptyMap<String, Long>())
  private var isSet = emptyMap<String, Long>()

  private inline fun <reified T> read(name: String): T? = app.prefs.getString(name, null)?.let { runCatching { json.decodeFromString<T>(it) }.getOrNull() }

  /** This timer was started here. */
  fun own(id: String) { owned = owned.takeLast(30) + id }

  /** What this watch should be making noise about now. The ones it rings itself come first. */
  fun ringing(at: Long = now()): List<WatchBoard.Item> = (mine(at) + Model.board.ringing).distinctBy { it.id }
    .filter { it.end != null && hushed[it.id] != it.end && at - it.end!! < Alarms.RING_FOR }
  private fun mine(at: Long) = Model.board.items.filter { it.isOver(at) && plans[it.id]?.end == it.end }
  /** The phone makes the noise for its own. */
  fun isLoud(at: Long = now()) = !Model.board.quiet && mine(at).any { hushed[it.id] != it.end }
  /** About to ring here. */
  fun soon(at: Long = now()) = Model.board.items.filter { it.end != null && it.end!! > at && it.end!! - at <= EARLY + 5_000 && plans[it.id]?.end == it.end }

  /** Makes the alarms fit the timers. */
  fun arrange() {
    val at = now()
    val items = Model.board.items.filter { it.id in owned && it.end != null && at - it.end!! < Alarms.RING_FOR }
    // A timer that is ringing keeps its plan, or it would fall silent.
    val wanted = items.filter { !it.isOver(at) || plans[it.id]?.end == it.end }.associate { it.id to it.end!! }
    for (id in isSet.keys + plans.keys - wanted.keys) alarms.cancel(goesOff(id))
    isSet = isSet.filterKeys { it in wanted }
    plans = wanted.mapValues { (id, end) -> plans[id]?.takeIf { it.end == end } ?: Plan(end) }
    for ((id, end) in wanted) {
      if (isSet[id] == end || end <= at) continue
      try {
        alarms.setAlarmClock(AlarmManager.AlarmClockInfo(maxOf(at + 100, end - EARLY), openApp()), goesOff(id))
        isSet = isSet + (id to end)
      } catch (e: SecurityException) { Log.w("Timers", "no alarm here, so the phone rings", e); continue }
      if (plans[id]?.claimed != true) claim(id, end)
    }
    hushed = hushed.filter { (id, end) -> (Model.board.items + Model.board.ringing).any { it.id == id && it.end == end } }
    if (ringing(at).isNotEmpty()) RingService.start()
  }

  private fun claim(id: String, end: Long) {
    scope.launch {
      if (Model.tell(WatchAsk(What.CLAIM, id, ms = end)) != null && plans[id]?.end == end) plans = plans + (id to Plan(end, claimed = true))
    }
  }

  /** The watch isn't worn: the phone rings on time. This rings too, since there is no telling how sure that is. */
  fun giveBack(id: String) { scope.launch { Model.tell(WatchAsk(What.RELEASE, id)) } }

  /** Quiet at once, whatever else has to happen first. */
  fun hush(id: String) {
    val end = (Model.board.items + Model.board.ringing).firstOrNull { it.id == id && it.isOver() }?.end ?: return
    hushed = hushed + (id to end)
  }

  fun openApp(): PendingIntent = PendingIntent.getActivity(app, 0, Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)

  private fun goesOff(id: String) = PendingIntent.getBroadcast(app, 0, Intent(app, AlarmReceiver::class.java).setAction(id), PendingIntent.FLAG_IMMUTABLE)

  /** Android lets an app start ringing from an alarm, even when it doesn't otherwise. */
  fun knock() {
    try { alarms.setAlarmClock(AlarmManager.AlarmClockInfo(now(), openApp()), goesOff("now")) } catch (e: SecurityException) { Log.e("Timers", "not allowed to ring", e) }
  }

  /** Null if this watch can't tell. */
  suspend fun isWorn(): Boolean? {
    val sensors = app.getSystemService(SensorManager::class.java)
    val sensor = sensors.getDefaultSensor(Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT) ?: return null
    return withTimeoutOrNull(1_500) {
      suspendCancellableCoroutine { go ->
        val listener = object : SensorEventListener {
          override fun onSensorChanged(event: SensorEvent) {
            sensors.unregisterListener(this)
            if (go.isActive) go.resume(event.values[0] != 0f)
          }
          override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
        }
        go.invokeOnCancellation { sensors.unregisterListener(listener) }
        sensors.registerListener(listener, sensor, SensorManager.SENSOR_DELAY_FASTEST)
      }
    }
  }
}

class AlarmReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) = RingService.start()
}

/** The watch restarted or the app was updated. Starting the app sets the alarms again. */
class RestoreReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) = NextTimer.update()
}

/** Stop, on the notification. */
class StopReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val item = WristAlarm.ringing().find { it.id == intent.action } ?: return
    val pending = goAsync()
    scope.launch { try { withTimeoutOrNull(9_000) { Model.stop(item) } } finally { pending.finish() } }
  }
}

/** Runs from just before a timer ends here until nothing rings any more. */
class RingService : Service() {
  private val ringer by lazy { Ringer(this) }
  private var work: Job? = null
  private var last = 0

  override fun onBind(intent: Intent?): IBinder? = null

  override fun onStartCommand(intent: Intent?, flags: Int, id: Int): Int {
    last = id
    show(WristAlarm.ringing())
    if (work == null) work = scope.launch { run() }
    return START_STICKY
  }

  private suspend fun run() {
    // The timer may have changed on the phone. Don't let a silent phone hold up the ring.
    Model.ask(WatchAsk(What.LOOK))
    val checked = mutableSetOf<String>()
    var shown: List<WatchBoard.Item>? = null
    var loud: Boolean? = null
    while (true) {
      val ringing = WristAlarm.ringing()
      val soon = WristAlarm.soon()
      if (ringing.isEmpty() && soon.isEmpty()) break
      if (ringing != shown) show(ringing)
      shown = ringing
      if (ringing.isEmpty()) { ringer.stop(); loud = null }
      else if (loud != WristAlarm.isLoud()) {
        ringer.stop()
        loud = WristAlarm.isLoud()
        ringer.start(quiet = !loud)
      }
      for (item in soon) if (checked.add("${item.id} ${item.end}")) scope.launch { if (WristAlarm.isWorn() == false) WristAlarm.giveBack(item.id) }
      delay((soon.minOfOrNull { it.end!! - now() } ?: 500).coerceIn(10, 500))
    }
    work = null
    ringer.stop()
    show(emptyList())
    ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
    stopSelf(last)
  }

  private fun show(ringing: List<WatchBoard.Item>) {
    ServiceCompat.startForeground(this, 1, quiet(ringing.firstOrNull()), ServiceInfo.FOREGROUND_SERVICE_TYPE_SYSTEM_EXEMPTED)
    // Wear OS shows a notification over the watch face, with its buttons, but never a service's own one. So there are two.
    val notes = NotificationManagerCompat.from(this)
    val item = ringing.firstOrNull() ?: return notes.cancel(2)
    try { notes.notify(2, loud(item)) } catch (e: SecurityException) { Log.w("Timers", "notifications are off", e) }
  }

  private val full get() = PendingIntent.getActivity(this, 1, Intent(this, RingActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)

  private fun loud(item: WatchBoard.Item): Notification {
    val stop = PendingIntent.getBroadcast(this, 0, Intent(this, StopReceiver::class.java).setAction(item.id), PendingIntent.FLAG_IMMUTABLE)
    return NotificationCompat.Builder(this, WatchApp.RINGING).setSmallIcon(R.drawable.ic_mark).setColor(0xFFFF9F0A.toInt()).setContentTitle(item.title).setContentText("Time’s up")
      .setCategory(NotificationCompat.CATEGORY_ALARM).setPriority(NotificationCompat.PRIORITY_MAX).setLocalOnly(true)
      // Some watches open the whole ring screen for this.
      .setContentIntent(full).setFullScreenIntent(full, true).setDeleteIntent(stop)
      .addAction(R.drawable.ic_stop, if (item.others.isEmpty()) "Stop" else "Stop mine", stop).build()
  }

  /** Keeps the service going and, while it rings, puts a way to the ring screen on the watch face. */
  private fun quiet(ringing: WatchBoard.Item?): Notification {
    val note = NotificationCompat.Builder(this, WatchApp.SOON).setSmallIcon(R.drawable.ic_mark).setContentTitle((ringing ?: WristAlarm.soon().firstOrNull())?.title ?: "Timers")
      .setContentText(if (ringing == null) "About to ring" else "Time’s up").setContentIntent(full).setOngoing(true).setLocalOnly(true).setSilent(true)
    if (ringing != null) OngoingActivity.Builder(this, 1, note).setStaticIcon(R.drawable.ic_mark).setTouchIntent(full).setStatus(Status.Builder().addTemplate("Time’s up").build()).build().apply(this)
    return note.build()
  }

  override fun onDestroy() {
    work?.cancel()
    work = null
    ringer.stop()
    NotificationManagerCompat.from(this).cancel(2)
  }

  companion object {
    fun start() {
      try { ContextCompat.startForegroundService(app, Intent(app, RingService::class.java)) } catch (e: IllegalStateException) { WristAlarm.knock() }
    }
  }
}
