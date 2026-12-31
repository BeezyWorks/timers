package com.beezyworks.timers.watch

import android.os.VibrationEffect
import android.os.VibratorManager
import android.os.Build
import android.os.Vibrator
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.WatchAnswer
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.WatchPaths
import com.beezyworks.timers.shared.json
import com.beezyworks.timers.shared.newId
import com.beezyworks.timers.shared.now
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/** The timers as the phone last described them. The phone makes every change; `WristAlarm` rings the timers started here. */
object Model {
  var board by mutableStateOf(runCatching { json.decodeFromString<WatchBoard>(app.prefs.getString("board", null)!!) }.getOrDefault(WatchBoard()))
    private set
  /** The phone is being asked for something. */
  var busy by mutableStateOf(false)
    private set
  var problem by mutableStateOf<String?>(null)

  data class Start(val title: String, val length: Long, val begun: Boolean = false)
  /** The timer being started, until the person has seen that it was. */
  var starting by mutableStateOf<Start?>(null)
    private set
  /** What was started on this watch lately, newest first. */
  var recents by mutableStateOf(runCatching { json.decodeFromString<List<WatchBoard.Preset>>(app.prefs.getString("recents", null)!!) }.getOrDefault(emptyList()))
    private set
  private var demo = false
  private var demoFails = false

  fun start(title: String, length: Long) {
    if (busy || starting != null) return
    // The watch picks the id, so it knows which timer is its own.
    val id = newId()
    WristAlarm.own(id)
    starting = Start(title, length)
    ask(WatchAsk(What.START, id, title, length)) {
      starting = starting?.copy(begun = true)
      val new = WatchBoard.Preset("$length $title", title, length)
      recents = (listOf(new) + recents.filter { it.id != new.id }).take(3)
      if (!demo) app.prefs.edit { putString("recents", json.encodeToString(recents)) }
      scope.launch { delay(1_200); starting = null }
    }
  }

  /** `done` runs once the phone has done it. */
  fun ask(ask: WatchAsk, done: () -> Unit = {}) {
    if (demo) return pretend(ask, done)
    if (ask.what == What.LOOK) { scope.launch { tell(ask) }; return }
    if (busy) return
    if (ask.what in listOf(What.DISMISS, What.CANCEL, What.ADD, What.NEXT)) WristAlarm.hush(ask.id)
    busy = true
    scope.launch {
      val answer = tell(ask)
      busy = false
      if (answer == null) fail(SILENT)
      else if (answer.problem != null) fail(answer.problem!!)
      else { buzz(VibrationEffect.EFFECT_CLICK); done() }
    }
  }

  /** Asks without holding up the screen. Null if the phone didn't answer. */
  suspend fun tell(ask: WatchAsk): WatchAnswer? {
    if (demo) return null
    // A little longer than the phone's limit, so it can't act after this gives up.
    val answer = withTimeoutOrNull(WatchAsk.PATIENCE + 2_000) {
      try {
        val phones = Wearable.getCapabilityClient(app).getCapability("timers_phone", CapabilityClient.FILTER_REACHABLE).await().nodes
        val phone = phones.firstOrNull { it.isNearby } ?: phones.firstOrNull() ?: return@withTimeoutOrNull null
        val data = Wearable.getMessageClient(app).sendRequest(phone.id, WatchPaths.ASK, json.encodeToString(ask).toByteArray()).await()
        json.decodeFromString<WatchAnswer>(data.decodeToString())
      } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
    } ?: return null
    if (WatchServer.token != answer.token) {
      WatchServer.token = answer.token
      scope.launch { WatchServer.register() }
    }
    take(answer.board)
    return answer
  }

  /**
   * Stops the ring everywhere this person has it. The phone and the server are both told, since either may be out of
   * reach; the server then tells the phone.
   */
  suspend fun stop(item: WatchBoard.Item) {
    WristAlarm.hush(item.id)
    if (demo) return take(board.copy(items = board.items - item, ringing = emptyList()))
    busy = true
    try {
      val phone = scope.async { tell(WatchAsk(What.DISMISS, item.id)) != null }
      val server = scope.async { !item.guest && WatchServer.dismiss(item) }
      if (phone.await() or server.await())
        take(board.copy(items = board.items.filter { it.id != item.id || !it.isOver() }, ringing = board.ringing.filter { it.id != item.id }))
      else fail("This watch couldn’t reach your phone or the internet, so your phone may still ring.")
    } finally { busy = false }
  }

  fun take(new: WatchBoard) {
    if (new != board) {
      board = new
      app.prefs.edit { putString("board", json.encodeToString(new)) }
      NextTimer.update()
    }
    WristAlarm.arrange()
  }

  /** The server says something changed, and the phone may not have heard. */
  suspend fun fetch() {
    val fresh = WatchServer.items() ?: return
    take(board.copy(items = fresh.map { item -> board.items.find { it.id == item.id }?.let { item.copy(others = it.others) } ?: item }))
  }

  private fun fail(why: String) {
    starting = null
    problem = why
    buzz(VibrationEffect.EFFECT_DOUBLE_CLICK)
  }

  fun buzz(effect: Int) {
    val vibrator = if (Build.VERSION.SDK_INT >= 31) app.getSystemService(VibratorManager::class.java).defaultVibrator else @Suppress("DEPRECATION") app.getSystemService(Vibrator::class.java)
    vibrator.vibrate(VibrationEffect.createPredefined(effect))
  }

  private const val SILENT = "Your phone didn’t answer, so nothing changed. It sets the alarms, so it needs to be nearby."

  /** Starts a timer after a moment, as a phone would. */
  private fun pretend(ask: WatchAsk, done: () -> Unit) {
    if (ask.what != What.START) return done()
    busy = true
    scope.launch {
      delay(3_000)
      busy = false
      if (demoFails) return@launch fail(SILENT)
      take(board.copy(items = board.items + WatchBoard.Item(ask.id, ask.title.ifEmpty { Length.short(ask.ms) }, ask.ms, now() + ask.ms, ask.ms)))
      done()
    }
  }

  /** Made-up timers, in debug builds: `--es demo list`, `ringing` or `idle`. With `idle,fail` the phone doesn't answer. */
  fun loadDemo(words: List<String>) {
    demo = true
    demoFails = "fail" in words
    recents = listOf("" to 90, "Rice" to 1080, "" to 420).map { WatchBoard.Preset("${it.second * 1000L} ${it.first}", it.first, it.second * 1000L) }
    fun item(title: String, total: Int, left: Double, paused: Boolean = false, others: List<String> = emptyList()) =
      WatchBoard.Item(title, title, total * MINUTE, if (paused) null else now() + (left * MINUTE).toLong(), (left * MINUTE).toLong(), others)
    val items = listOf(item("Rice", 18, 4.2), item("Veggies", 20, if ("ringing" in words) -0.1 else 13.4, others = listOf("Dina")), item("45 min", 45, 31.5), item("Dough", 90, 62.0, paused = true))
    take(WatchBoard(if ("idle" in words) emptyList() else items, listOf("Rice" to 18, "Cookies" to 12, "Steak" to 8).map { WatchBoard.Preset(it.first, it.first, it.second * MINUTE) }))
  }
}
