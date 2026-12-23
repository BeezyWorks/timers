package com.beezyworks.timers

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Build
import android.util.AtomicFile
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import com.beezyworks.timers.shared.Alarms
import com.beezyworks.timers.shared.Entry
import com.beezyworks.timers.shared.Entry.State
import com.beezyworks.timers.shared.Wish
import com.beezyworks.timers.shared.json
import com.beezyworks.timers.shared.now
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/**
 * The only thing that sets alarms. The app, pushes and the watch all come through here, one at a time, and each timer
 * remembers the newest server change it has seen: late news is ignored. `Alarms` has the rules; this carries them out.
 */
object AlarmBook {
  class Refused(cause: Throwable) : Exception(cause)

  private val lock = Mutex()
  private val file = AtomicFile(File(app.device.filesDir, "alarms.json"))
  @Volatile private var book: Map<String, Entry> =
    runCatching { json.decodeFromString<Map<String, Entry>>(file.readFully().decodeToString()) }.getOrDefault(emptyMap())
  private val alarms = app.getSystemService(AlarmManager::class.java)

  private val rings = MutableStateFlow(ringingIn(book))
  /** What is ringing on this phone, first one first. */
  val ringing = rings.asStateFlow()

  /** This phone, and the watch paired with it, vibrate without a sound. */
  var vibrateOnly: Boolean
    get() = app.prefs.getBoolean("vibrateOnly", false)
    set(on) = app.prefs.edit { putBoolean("vibrateOnly", on) }

  val isAllowed get() = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()

  /** Android forgets alarms when the phone restarts or the app is force stopped, so every start of the app sets them again. */
  fun begin() { scope.launch { restore() } }

  suspend fun restore() = edit(again = true) { book -> book.mapValues { Alarms.due(it.value, now()) } }

  /** Whether the alarm is as asked. `seq` is the server's change number, or null for something done on this phone just now. */
  suspend fun apply(wish: Wish, seq: Int?): Boolean {
    var done = false
    edit { book ->
      val entry = Alarms.decide(book[wish.id], wish, seq, now()) ?: return@edit book
      done = !wish.on || wish.endsAt == null || entry.state != State.OFF
      book + (wish.id to entry)
    }
    return done
  }

  /** Makes this phone's alarms match everything the app knows as of server change `seq`, or for certain if null. */
  suspend fun match(wishes: List<Wish>, seq: Int?, guests: List<Pair<Wish, Int>>) =
    edit { Alarms.match(it, wishes, seq, guests, now()) }

  /** The watch will ring for this end time, or with null it won't. Apply the timer again afterwards. */
  suspend fun setWatch(id: String, endsAt: Long?) = edit { book -> book[id]?.let { book + (id to it.copy(watch = endsAt)) } ?: book }

  /** An alarm went off. */
  suspend fun fire(id: String) = edit { book -> book[id]?.let { book + (id to Alarms.due(it, now())) } ?: book }

  /** The server says time's up. */
  suspend fun bell(wish: Wish, seq: Int) = edit { book -> Alarms.bell(book[wish.id], wish, seq, now())?.let { book + (wish.id to it) } ?: book }

  /** Quiet at once, whatever else has to happen first. */
  suspend fun hush(id: String) = edit { book -> book[id]?.takeIf { it.state == State.RINGING }?.let { book + (id to it.copy(state = State.OFF)) } ?: book }

  /** Nobody answered for an hour. */
  suspend fun giveUp() = edit { book ->
    book.mapValues { (_, e) -> if (e.state == State.RINGING && now() - (e.wish.endsAt ?: 0) >= Alarms.RING_FOR) e.copy(state = State.OFF) else e }
  }

  fun entry(id: String): Entry? = book[id]

  // Under the lock

  private suspend fun edit(again: Boolean = false, work: (Map<String, Entry>) -> Map<String, Entry>) = lock.withLock {
    withContext(Dispatchers.Default + NonCancellable) {
      val old = book
      val new = work(old).filterValues { it.state != State.OFF || it.touched > now() - 8 * 86_400_000L }.toMutableMap()
      if (new == old && !again) return@withContext
      var refusal: Exception? = null
      for ((id, entry) in new.toMap()) {
        val was = old[id]
        if (entry == was && !again) continue
        try { settle(was, entry, again) } catch (e: SecurityException) {
          refusal = e
          // So the next try doesn't think it is already set.
          new[id] = entry.copy(state = State.OFF, rings = null)
        }
      }
      book = new
      save(new)
      rings.value = ringingIn(new)
      if (rings.value.isNotEmpty() && (again || ringingIn(old) != rings.value)) RingService.start()
      withContext(Dispatchers.Main) { WatchLink.update() }
      refusal?.let { throw Refused(it) }
    }
  }

  private fun ringingIn(book: Map<String, Entry>) = book.values.filter { it.state == State.RINGING }.sortedBy { it.wish.endsAt }

  private fun settle(was: Entry?, entry: Entry, again: Boolean) {
    if (entry.state == State.COUNTING) {
      if (again || was?.state != State.COUNTING || was.rings != entry.rings) set(entry.wish.id, entry.rings!!)
    } else if (was?.state == State.COUNTING) alarms.cancel(goesOff(entry.wish.id))
    val shows = entry.state == State.COUNTING || entry.state == State.PAUSED
    if (shows) {
      if (again || was?.state != entry.state || was.wish != entry.wish) Notes.running(entry)
    } else if (was?.state == State.COUNTING || was?.state == State.PAUSED) Notes.clearRunning(entry.wish.id)
    // "From Dina" is old news once it rings or is over.
    if (!shows && was != null && was.state != entry.state) Notes.clearPeople(entry.wish.id)
  }

  /** As an alarm clock's alarm, which comes on time even when the phone has been asleep for hours. */
  private fun set(id: String, at: Long) = alarms.setAlarmClock(AlarmManager.AlarmClockInfo(at, Notes.openApp()), goesOff(id))

  private fun goesOff(id: String) = PendingIntent.getBroadcast(
    app, 0, Intent(app, AlarmReceiver::class.java).setAction(id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

  private fun save(book: Map<String, Entry>) {
    val out = file.startWrite()
    try {
      out.write(json.encodeToString(book).toByteArray())
      file.finishWrite(out)
    } catch (e: Exception) {
      Log.e("Timers", "couldn't save the alarms", e)
      file.failWrite(out)
    }
  }
}
