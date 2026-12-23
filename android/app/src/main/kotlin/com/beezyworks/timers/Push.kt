package com.beezyworks.timers

import com.beezyworks.timers.shared.Entry
import com.beezyworks.timers.shared.Net
import com.beezyworks.timers.shared.Pomodoro
import com.beezyworks.timers.shared.Wish
import com.beezyworks.timers.shared.json
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable

/** Android starts this for every push, even with the app closed. */
class PushService : FirebaseMessagingService() {
  override fun onNewToken(token: String) { scope.launch { Account.gotPushToken(token) } }

  /** Runs on a thread of its own. The phone may go back to sleep once this returns. */
  override fun onMessageReceived(message: RemoteMessage) = runBlocking<Unit> {
    withTimeoutOrNull(15_000) { withContext(Dispatchers.Main) { Push.take(message.data) } }
  }
}

/** What the server says has changed. */
object Push {
  @Serializable private data class Timer(
    val id: String, val label: String = "", val kind: String, val endsAt: Long? = null, val left: Long? = null, val total: Long = 0,
    val seq: Int, val receipt: String? = null, val user: String, val others: Boolean = false, val pomodoro: Pomodoro? = null)
  @Serializable private data class Offer(val id: String, val user: String)
  /** The `user` of a push for a timer that came by a link. */
  private const val GUEST = "guest"

  suspend fun take(data: Map<String, String>) {
    val title = data["title"] ?: "Timer"
    val body = data["body"] ?: ""
    data["offer"]?.let { read<Offer>(it) }?.let { if (it.user == Account.me?.user?.id) Notes.offer(it.id, title, body) }
    data["timer"]?.let { read<Timer>(it) }?.let { timer(it, title, body) }
    TimerStore.refresh()
  }

  private inline fun <reified T> read(text: String): T? = runCatching { json.decodeFromString<T>(text) }.getOrNull()

  private suspend fun timer(t: Timer, title: String, body: String) {
    // After a sign-out, or once a guest's timer was removed, one may still be on its way.
    if (if (t.user == GUEST) !TimerStore.isGuest(t.id) else t.user != Account.me?.user?.id) return
    val wish = Wish(t.id, t.label, t.total, t.endsAt, t.left, on = t.kind != "off", others = t.others, guest = t.user == GUEST, pomodoro = t.pomodoro)
    if (t.kind == "ring") {
      AlarmBook.bell(wish, t.seq)
      return
    }

    val was = AlarmBook.entry(t.id)?.state
    val done = try { AlarmBook.apply(wish, t.seq) } catch (e: AlarmBook.Refused) {
      return Notes.people(t.id, title, "$body. This phone couldn’t set the alarm. Open All the Timers to allow alarms.", t.endsAt)
    }
    // An older push than what this phone knows.
    if (!done) return
    if (t.kind == "handed") Notes.people(t.id, title, body, t.endsAt)
    if (t.kind == "off") {
      // An offer that was answered elsewhere, or is over.
      Notes.clearPeople(t.id)
      if (was != null && was != Entry.State.OFF && !app.visible) Notes.news(t.id, title, body)
    }
    if (t.receipt != null) runCatching { Net.send("POST", "${Net.timers}/v1/receipts/${t.receipt}") }
  }
}
