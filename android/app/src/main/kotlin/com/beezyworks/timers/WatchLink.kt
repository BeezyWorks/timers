package com.beezyworks.timers

import android.util.Log
import com.beezyworks.timers.shared.WatchAnswer
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.WatchPaths
import com.beezyworks.timers.shared.json
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.TaskCompletionSource
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableListenerService
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull

/**
 * The phone's end of the watch app. The phone makes every change and sets an alarm for every timer. For one started on the
 * watch, the watch rings first and the phone a minute later, unless it was stopped.
 */
object WatchLink {
  private var sent: WatchBoard? = null

  /** Leaves the timers where the watch finds them, if it doesn't have them yet. */
  fun update() {
    val board = TimerStore.watchBoard
    if (board == sent || !app.isUnlocked) return
    sent = board
    scope.launch {
      try {
        Wearable.getDataClient(app).putDataItem(PutDataRequest.create(WatchPaths.BOARD).setData(json.encodeToString(board).toByteArray()).setUrgent()).await()
      } catch (e: CancellationException) { throw e } catch (e: Exception) {
        // Most phones have no watch.
        Log.d("Timers", "no watch: ${e.message}")
      }
    }
  }

  suspend fun answer(data: ByteArray): ByteArray {
    val store = TimerStore
    val ask = runCatching { json.decodeFromString<WatchAsk>(data.decodeToString()) }.getOrNull()
    if (ask != null && !ask.isStale) with(ask) {
      when (what) {
        // Something may have changed elsewhere without waking this app. Don't keep the watch waiting for it.
        What.LOOK -> { val looking = scope.launch { store.refresh() }; withTimeoutOrNull(3_000) { looking.join() } }
        What.START -> store.start(title, ms, id = id)
        What.CLAIM -> store.watchRings(id, ms)
        What.RELEASE -> store.watchRings(id, null)
        What.PAUSE -> store.pause(id)
        What.RESUME -> store.resume(id)
        What.ADD -> store.add(ms, id)
        What.NEXT -> store.next(id)
        What.DISMISS -> { AlarmBook.hush(id); store.dismiss(id) }
        What.CANCEL -> { AlarmBook.hush(id); store.cancel(id) }
      }
    }
    // Only say it is done once the alarm is really set.
    store.alarmsSettled()
    val answer = WatchAnswer(store.watchBoard, store.problem, Account.token)
    store.problem = null
    return json.encodeToString(answer).toByteArray()
  }
}

/** Android starts this when the watch asks for something. */
class WatchListener : WearableListenerService() {
  override fun onRequest(node: String, path: String, data: ByteArray): Task<ByteArray>? {
    if (path != WatchPaths.ASK) return null
    val answer = TaskCompletionSource<ByteArray>()
    scope.launchSafely({ answer.setException(it as? Exception ?: RuntimeException(it)) }) { answer.setResult(WatchLink.answer(data)) }
    return answer.task
  }
}
