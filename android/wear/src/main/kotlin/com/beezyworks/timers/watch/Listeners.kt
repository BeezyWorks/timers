package com.beezyworks.timers.watch

import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.WatchPaths
import com.beezyworks.timers.shared.json
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.DataEventBuffer
import com.google.android.gms.wearable.WearableListenerService
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/** The phone left a new list of timers. Android starts the app for it. */
class PhoneListener : WearableListenerService() {
  override fun onDataChanged(events: DataEventBuffer) {
    for (event in events) {
      if (event.type != DataEvent.TYPE_CHANGED || event.dataItem.uri.path != WatchPaths.BOARD) continue
      val board = event.dataItem.data?.let { runCatching { json.decodeFromString<WatchBoard>(it.decodeToString()) }.getOrNull() } ?: continue
      runBlocking(Dispatchers.Main) { Model.take(board) }
    }
  }
}

/** The server pushes here too when a timer changes, so the watch is right even if the phone's app never woke. */
class PushService : FirebaseMessagingService() {
  override fun onNewToken(token: String) { scope.launch { WatchServer.register(token) } }
  override fun onMessageReceived(message: RemoteMessage) = runBlocking<Unit> {
    if ("fetch" in message.data) withTimeoutOrNull(15_000) { withContext(Dispatchers.Main) { Model.fetch() } }
  }
}
