package com.beezyworks.timers

import android.util.AtomicFile
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.beezyworks.timers.shared.HOUR
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Op
import com.beezyworks.timers.shared.Pomodoro
import com.beezyworks.timers.shared.SharedTimer
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.Wish
import com.beezyworks.timers.shared.andList
import com.beezyworks.timers.shared.json
import com.beezyworks.timers.shared.newId
import com.beezyworks.timers.shared.now
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.File
import java.io.IOException

@Serializable data class Preset(val id: String = newId(), val label: String, val total: Long)

@Serializable
data class Settings(
  /** New timers are visible to the household. */
  val sharedByDefault: Boolean = false,
  /** Timers people push to me ring only after I accept them. */
  val askFirst: Boolean = false,
  val presets: List<Preset> = listOf(
    Preset(label = "Rice", total = 18 * MINUTE), Preset(label = "Cookies", total = 12 * MINUTE), Preset(label = "Steak", total = 8 * MINUTE)),
  /** The lengths a new Pomodoro gets. */
  val pomodoro: Pomodoro = Pomodoro(),
)

/**
 * The timers, and everything a person can do to them. Changes show and set alarms at once, then go to the server in order;
 * with no signal they wait here. Signed out, everything stays on this phone and there is no server. Main thread only.
 */
object TimerStore {
  @Serializable private data class Snapshot(
    /** The server's clock when it answered. */
    val now: Long = 0, val seq: Int = 0, val timers: List<HouseTimer> = emptyList())
  /** A timer that came by a link, from another household or with no account at all. */
  @Serializable private data class Guest(val code: String, val shared: SharedTimer)
  @Serializable private data class Saved(
    val snapshot: Snapshot, val waiting: List<Op>, val settings: Settings, val settingsWaiting: Boolean, val guests: List<Guest>)
  @Serializable private data class SettingsAnswer(val settings: Settings? = null)

  /** Everything this person can see, soonest first, with paused ones last. */
  var timers: List<HouseTimer> by mutableStateOf(emptyList())
    private set
  var settings by mutableStateOf(Settings())
    private set
  /** Something went wrong that the person should know. The screen shows it and sets it back to null. */
  var problem: String? by mutableStateOf(null)
  /** The code of a link that was just opened. The screen asks about it and sets it back to null. */
  var openedLink: String? by mutableStateOf(null)
  /** Changes are waiting for a signal. */
  var isOffline by mutableStateOf(false)
    private set
  /** This phone and its watch vibrate without a sound. Set per phone, not per person. */
  var vibrateOnly by mutableStateOf(AlarmBook.vibrateOnly)
    private set

  /** Running, paused or ringing for me. */
  val mine get() = timers.filter { it.rings }
  /** Other people's, which I can see but don't ring here. A finished one is of no interest. */
  val household get() = timers.filter { !it.rings && it.offeredBy == null && !it.isOver() }
  /** Ones people want to share with me, waiting for a yes or no. */
  val offers get() = timers.filter { it.offeredBy != null && !it.isOver() }

  private var snapshot = Snapshot()
  private var waiting = emptyList<Op>()
  private var settingsWaiting = false
  private var guests = emptyList<Guest>()
  private var sending: Job? = null
  private var matching: Job? = null
  private var demo = false
  private val myId get() = Account.me?.user?.id ?: ""
  private val file = AtomicFile(File(app.device.filesDir, "timers.json"))

  init {
    runCatching { json.decodeFromString<Saved>(file.readFully().decodeToString()) }.getOrNull()?.let {
      snapshot = it.snapshot; waiting = it.waiting; settings = it.settings; settingsWaiting = it.settingsWaiting; guests = it.guests
      timers = list()
    }
  }

  // What a person can do

  /** Starts a timer here and for `people`. Returns null if it is too short to be one. */
  fun start(label: String = "", length: Long, shared: Boolean? = null, people: List<String> = emptyList(), id: String? = null): String? {
    if (length < 1000) return null
    val new = id ?: newId()
    change(Op("start", new, label = label, total = length, endsAt = now() + length, shared = shared ?: settings.sharedByDefault, people = people))
    return new
  }

  fun start(preset: Preset) = start(preset.label, preset.total)

  /** Private unless asked otherwise, whatever other timers are: it is usually for one person. */
  fun startPomodoro(shared: Boolean = false, people: List<String> = emptyList()): String {
    val round = settings.pomodoro
    val id = newId()
    change(Op("start", id, label = round.label, total = round.length, endsAt = now() + round.length, shared = shared, people = people, pomodoro = round))
    return id
  }

  /** Starts a Pomodoro's next round, whether or not this one is over. */
  fun next(id: String) {
    val round = timer(id)?.pomodoro?.next ?: return
    change(Op("next", id, endsAt = now() + round.length, step = round.step))
  }

  fun pause(id: String) {
    val t = timer(id) ?: return
    if (!t.isPaused && !t.isOver()) change(Op("time", id, total = t.total, left = t.remaining()))
  }

  fun resume(id: String) {
    val t = timer(id) ?: return
    if (t.isPaused) change(Op("time", id, total = t.total, endsAt = now() + t.remaining()))
  }

  fun pauseOrResume(t: HouseTimer) = if (t.isPaused) resume(t.id) else pause(t.id)

  /** Adds or, if negative, takes away. On a ringing timer it starts again with just that much. */
  fun add(ms: Long, id: String) {
    val t = timer(id) ?: return
    val left = maxOf(1000, t.remaining() + ms)
    val total = if (t.isOver()) left else maxOf(t.total + ms, left)
    change(if (t.isPaused) Op("time", id, total = total, left = left) else Op("time", id, total = total, endsAt = now() + left))
  }

  /** Silences the ring on all my devices. Other people's keep ringing. */
  fun dismiss(id: String) { change(Op("dismiss", id, endsAt = timer(id)?.endsAt ?: return)) }

  /** The watch will ring at `end`, so this phone waits a minute longer. With null the watch can't, and this phone rings on time. */
  fun watchRings(id: String, end: Long?) {
    val wish = timer(id)?.let(::wish) ?: return
    match {
      AlarmBook.setWatch(id, end)
      AlarmBook.apply(wish, null)
    }
  }

  /** Ends it for everyone. */
  fun cancel(id: String) = change(Op("cancel", id))
  fun rename(id: String, label: String) = change(Op("label", id, label = label))
  /** Owner only. */
  fun setShared(id: String, shared: Boolean) = change(Op("share", id, shared = shared))
  /** Makes it ring on someone else's devices too. */
  fun push(id: String, person: String) = change(Op("push", id, person = person))
  /** Whether it rings on my devices. */
  fun setRings(id: String, on: Boolean) = change(Op("ring", id, on = on))

  /** Yes or no to a timer someone wants to share. */
  fun answer(id: String, yes: Boolean) {
    setRings(id, yes)
    Notes.clearPeople(id)
  }

  /** The same from the notification's own buttons. Nobody is looking at the app, so a yes that didn't work has to say so. */
  suspend fun answerFromNotification(id: String, yes: Boolean) {
    refresh()
    val name = timer(id)?.title
    fromOutside(id) { answer(id, yes) }
    if (!yes) return
    val set = timer(id)?.let { it.rings && !it.isOver() } ?: false
    if (set && !isOffline && problem == null) return
    Notes.people(newId(), name ?: "Timer", problem ?: if (isOffline) "No signal, so this timer may not ring here. Open All the Timers to check." else "That timer is already over.")
    problem = null
  }

  fun changeVibrateOnly(on: Boolean) {
    vibrateOnly = on
    AlarmBook.vibrateOnly = on
    WatchLink.update()
  }

  fun save(settings: Settings) {
    this.settings = settings
    settingsWaiting = true
    keep()
    send()
  }

  // Handy for screens

  fun timer(id: String) = timers.find { it.id == id }
  fun isMine(t: HouseTimer) = t.owner == myId
  fun name(person: String) = if (person == myId) "You" else Account.me?.household?.members?.find { it.id == person }?.name ?: "Someone"
  /** The household, without me. */
  val others get() = Account.me?.household?.members?.filter { it.id != myId }.orEmpty()
  /** Everyone else it is still set to ring for. */
  fun company(t: HouseTimer) = t.people.filter { p -> !p.dismissed && others.any { it.id == p.id } }
  fun names(people: List<HouseTimer.Person>) = people.map { name(it.id) }.andList()
  /** Whether turning it off for me leaves it there for someone. Otherwise that is just cancelling. */
  fun canLeave(t: HouseTimer) = t.shared || company(t).isNotEmpty()

  /** Cancels at once if it's mine alone. Returns false if the person should be asked, because it ends for others too. */
  fun cancelIfAlone(t: HouseTimer): Boolean {
    if (t.guests > 0 || company(t).isNotEmpty() || !(isMine(t) || t.linkFrom != null)) return false
    cancel(t.id)
    return true
  }

  // Keeping up

  /** While the app is on screen. */
  suspend fun keepFresh() {
    if (demo) return
    // In case the app was closed before an alarm was set, or alarms were only allowed just now.
    matchAll(if (Account.isSignedIn) snapshot.seq else null)
    scope.launch { Account.findPushToken() }
    val token = Account.token
    if (!settingsWaiting && token != null) {
      val theirs = runCatching { Server.call<SettingsAnswer>("GET", "settings", token) }.getOrNull()?.settings
      if (theirs != null && !settingsWaiting) settings = theirs
    }
    while (true) {
      refresh()
      delay(10_000)
    }
  }

  suspend fun refresh() {
    if (demo) return
    if (Account.isSignedIn) refreshMine() else refreshAlone()
    refreshGuests()
  }

  private suspend fun refreshMine() {
    val token = Account.token ?: return
    send()
    sending?.join()
    if (waiting.isNotEmpty()) return
    try { take(Server.call("GET", "timers", token)) } catch (e: IOException) {} catch (e: Problem) {}
  }

  /** For buttons outside the app: does it, and stays awake until the server knows. */
  suspend fun fromOutside(id: String?, work: TimerStore.() -> Unit) {
    // A push may have set that alarm while this app was closed, so it may be news here.
    if (id != null && timer(id) == null) refresh()
    work()
    sending?.join()
    matching?.join()
  }

  /** Waits until this phone's alarms are as last asked. */
  suspend fun alarmsSettled() { matching?.join() }

  /** Timers and presets made before signing in go to the account. */
  fun signedIn() {
    val token = Account.token ?: return
    if (demo) return
    val local = snapshot
    val mine = settings
    val hadChanges = settingsWaiting
    snapshot = Snapshot()
    settingsWaiting = false
    waiting = local.timers.filter { !it.isOver() }.flatMap { t ->
      // The server ignores a start it has seen before, so signing in again is safe.
      val start = Op("start", t.id, label = t.label, total = t.total, endsAt = t.endsAt ?: (now() + t.remaining()), shared = false, pomodoro = t.pomodoro)
      if (t.isPaused) listOf(start, Op("time", t.id, total = t.total, left = t.left)) else listOf(start)
    }
    changed()
    scope.launch {
      val answer = runCatching { Server.call<SettingsAnswer>("GET", "settings", token) }.getOrNull()
      if (answer != null && !settingsWaiting) {
        val theirs = answer.settings
        save(when {
          theirs == null -> mine
          hadChanges -> theirs.copy(presets = theirs.presets + mine.presets.filter { p -> theirs.presets.none { it.label == p.label && it.total == p.total } })
          else -> theirs
        })
      }
      refresh()
    }
  }

  /**
   * After signing out, or when the sign-in ran out. What rings here keeps ringing, as timers of this phone alone: losing a
   * sign-in must never mean a missed alarm.
   */
  fun signedOut() {
    if (demo) return
    sending?.cancel()
    val kept = timers.filter { it.rings && it.linkFrom == null }
      .map { it.copy(owner = "", shared = false, people = listOf(HouseTimer.Person("")), guests = 0, asked = emptyList()) }
    settings = settings.copy(sharedByDefault = false, askFirst = false)
    snapshot = Snapshot(timers = kept)
    waiting = emptyList()
    settingsWaiting = false
    changed()
    matchAll(null)
  }

  /** Signed out: drops rings nobody answered for an hour, as the server does. */
  private fun refreshAlone() {
    val old = now() - HOUR
    if (snapshot.timers.none { (it.endsAt ?: Long.MAX_VALUE) < old }) return
    snapshot = snapshot.copy(timers = snapshot.timers.mapNotNull { if ((it.endsAt ?: Long.MAX_VALUE) >= old) it else it.waitingForNext() })
    changed()
    matchAll(null)
  }

  // Links

  /** A link to one of my timers, for someone outside the household. */
  suspend fun link(id: String): String {
    if (demo) return "https://timers.baderech.app/t/DEMQDEMQDEMQ"
    // It may have been started a moment ago, and the server has to know it first.
    send()
    sending?.join()
    if (waiting.isNotEmpty()) throw GuestLink.Unreachable()
    val token = Account.token ?: throw Problem("Please sign in.")
    @Serializable data class Answer(val url: String)
    return Server.call<Answer>("POST", "links", token, buildJsonObject { put("timer", id) }.toString()).url
  }

  /** Rings here for a timer someone sent a link to. */
  suspend fun join(code: String) {
    val shared = GuestLink.join(code, Account.pushToken)
    val id = shared.timer.id
    // From home after all, so it is here already or can be.
    if (timers.any { it.id == id && it.linkFrom == null }) {
      GuestLink.leave(code)
      return setRings(id, true)
    }
    guests = guests.filter { it.shared.timer.id != id } + Guest(code, shared)
    guestsChanged()
  }

  fun isGuest(id: String) = guests.any { it.shared.timer.id == id }

  /** This phone's push address arrived, maybe after it joined. */
  suspend fun rejoin() {
    for (guest in guests) runCatching { GuestLink.join(guest.code, Account.pushToken ?: return) }
  }

  private suspend fun refreshGuests() {
    for (guest in guests) {
      val id = guest.shared.timer.id
      try {
        val fresh = GuestLink.refresh(guest.code)
        // It may have been stopped here, or moved on, in the meantime.
        val here = guests.find { it.code == guest.code } ?: continue
        if (fresh.seq < here.shared.seq || fresh == here.shared) continue
        guests = guests.map { if (it.code == guest.code) it.copy(shared = fresh) else it }
        guestsChanged()
      } catch (e: GuestLink.Over) { drop(id) } catch (e: GuestLink.Failure) {} catch (e: Problem) {}
    }
    // Rings nobody answered for an hour.
    for (guest in guests) if ((guest.shared.timer.endsAt ?: Long.MAX_VALUE) < now() - HOUR) drop(guest.shared.timer.id)
  }

  /** Stops it on this phone. It goes on for everyone else. */
  private fun leave(id: String) {
    val guest = guests.find { it.shared.timer.id == id } ?: return
    drop(id)
    scope.launch { GuestLink.leave(guest.code) }
  }

  private fun drop(id: String) {
    guests = guests.filter { it.shared.timer.id != id }
    guestsChanged()
    match { AlarmBook.apply(Wish.off(id), null) }
  }

  private fun guestsChanged() {
    changed()
    for (guest in guests) match { AlarmBook.apply(wish(HouseTimer.of(guest.shared)), guest.shared.seq) }
  }

  // Inside

  /** Makes this phone's alarms match the timers here. `seq` is the household's; a guest's timer has its own. */
  private fun matchAll(seq: Int?) {
    val wishes = timers.filter { it.linkFrom == null }.map(::wish)
    val visiting = guests.map { wish(HouseTimer.of(it.shared)) to it.shared.seq }
    match(quietly = true) { AlarmBook.match(wishes, seq, visiting) }
  }

  private fun wish(t: HouseTimer) = Wish(
    t.id, t.label, t.total, t.endsAt, t.left, on = t.rings,
    others = t.linkFrom == null && t.people.any { it.id != myId && !it.dismissed }, guest = t.linkFrom != null, pomodoro = t.pomodoro)

  private fun change(op: Op) {
    if (timer(op.id)?.linkFrom != null) {
      // Not mine to change. Whatever would end it only ends it here.
      if (op.op == "dismiss" || op.op == "cancel" || op.on == false) leave(op.id)
      return
    }
    if (Account.isSignedIn || demo) waiting = waiting + op else snapshot = snapshot.copy(timers = op.applyTo(snapshot.timers, myId))
    timers = list()
    // This phone first: the alarm must not wait for the network.
    val wish = timer(op.id)?.let(::wish) ?: Wish.off(op.id)
    match { AlarmBook.apply(wish, null) }
    keep()
    send()
  }

  /** Alarm changes happen one after another, in the order they were made. */
  private fun match(quietly: Boolean = false, work: suspend () -> Unit) {
    if (demo) return
    val before = matching
    matching = scope.launch {
      before?.join()
      try { work() } catch (e: AlarmBook.Refused) {
        Log.w("Timers", "alarm not set", e)
        // A timer that can't ring must never look like one that will.
        if (!quietly) problem = "All the Timers isn’t allowed to set alarms, so it won’t ring here. Turn on Alarms & reminders for All the Timers in Settings."
      }
    }
  }

  private fun take(fresh: Snapshot) {
    // Answers can arrive out of order.
    if (fresh.now < snapshot.now) return
    snapshot = fresh
    changed()
    matchAll(fresh.seq)
  }

  private fun send() {
    val token = Account.token
    if (demo || sending != null || token == null || (waiting.isEmpty() && !settingsWaiting)) return
    // Android may freeze the app as soon as it leaves the screen. This finishes the job if so.
    SendJob.plan()
    val job = scope.launch {
      while (waiting.isNotEmpty()) {
        val op = waiting.first()
        try {
          val fresh: Snapshot = Server.call("POST", "timers", token, json.encodeToString(op), Account.deviceId)
          waiting = waiting.drop(1)
          isOffline = false
          take(fresh)
        } catch (e: Problem) {
          if (e.status !in 400..499) { isOffline = true; return@launch }
          if (e.signedOut) return@launch
          // The server said no, so put things back as they were.
          waiting = waiting.drop(1)
          problem = e.message
          changed()
          matchAll(snapshot.seq)
        } catch (e: IOException) {
          isOffline = true
          return@launch
        }
      }
      if (settingsWaiting) {
        val sent = settings
        try {
          Server.call<JsonObject>("PUT", "settings", token, json.encodeToString(sent))
          if (settings == sent) settingsWaiting = false
        } catch (e: IOException) {} catch (e: Problem) {}
        keep()
      }
      if (waiting.isEmpty() && !settingsWaiting) SendJob.forget()
    }
    sending = job
    job.invokeOnCompletion { if (sending === job) sending = null }
  }

  /** What the server last said, plus what it hasn't heard yet. */
  private fun list(): List<HouseTimer> {
    var list = snapshot.timers
    for (op in waiting) list = op.applyTo(list, myId)
    // If a timer is here both ways, the household's own is the one that can be changed.
    list = list + guests.map { HouseTimer.of(it.shared) }.filter { g -> list.none { it.id == g.id } }
    return list.sortedWith(compareBy({ it.endsAt ?: Long.MAX_VALUE }, { it.id }))
  }

  private fun changed() {
    timers = list()
    keep()
  }

  private fun keep() {
    if (demo) return
    WatchLink.update()
    val out = file.startWrite()
    try {
      out.write(json.encodeToString(Saved(snapshot, waiting, settings, settingsWaiting, guests)).toByteArray())
      file.finishWrite(out)
    } catch (e: IOException) {
      Log.e("Timers", "couldn't save the timers", e)
      file.failWrite(out)
    }
  }

  val watchBoard: WatchBoard get() {
    fun item(t: HouseTimer) = WatchBoard.Item(
      t.id, t.title, t.total, t.endsAt, t.left ?: 0, company(t).map { name(it.id) }, guest = t.linkFrom != null, next = t.pomodoro?.startNext)
    return WatchBoard(
      // One that came by a link can't be changed, and the watch's list has only buttons that do. Its ring still shows there.
      items = mine.filter { it.linkFrom == null }.map(::item),
      presets = settings.presets.map { WatchBoard.Preset(it.id, it.label, it.total) },
      ringing = AlarmBook.ringing.value.map { e ->
        timer(e.wish.id)?.let(::item) ?: WatchBoard.Item(e.wish.id, e.wish.title, e.wish.total, e.wish.endsAt, guest = e.wish.guest, next = e.wish.pomodoro?.startNext)
      },
      quiet = vibrateOnly,
    )
  }

  /** Made-up timers and people, no server and no alarms. See `Demo.kt`. */
  fun loadDemo(timers: List<HouseTimer>) {
    demo = true
    waiting = emptyList()
    guests = emptyList()
    settings = Settings()
    snapshot = Snapshot(1, 0, timers)
    this.timers = list()
  }
}

/** Runs something that may fail, and says how it ended. */
fun CoroutineScope.launchSafely(failed: (Throwable) -> Unit, ended: () -> Unit = {}, work: suspend () -> Unit) = launch {
  try { work() } catch (e: CancellationException) { throw e } catch (e: Exception) { failed(e) } finally { ended() }
}
