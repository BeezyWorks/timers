package com.beezyworks.timers.watch

import android.content.Context
import android.os.UserManager
import androidx.core.content.edit
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.Net
import com.beezyworks.timers.shared.Pomodoro
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.json
import com.beezyworks.timers.shared.newId
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.io.IOException

/** What the watch says to the server itself. Everything else goes through the phone. */
object WatchServer {
  /** Kept where only an unlocked watch can read it. */
  private val secrets get() = if (app.getSystemService(UserManager::class.java).isUserUnlocked) app.getSharedPreferences("account", Context.MODE_PRIVATE) else null
  var token: String?
    get() = secrets?.getString("token", null)
    set(new) { secrets?.edit { putString("token", new) } }

  /** Stops the ring on all of this person's devices. It doesn't say which device it is, so the server tells them all. */
  suspend fun dismiss(item: WatchBoard.Item): Boolean {
    val end = item.end ?: return false
    return send("POST", "timers", buildJsonObject { put("op", "dismiss"); put("id", item.id); put("endsAt", end) }.toString()) != null
  }

  @Serializable private data class Answer(val timers: List<Timer>)
  @Serializable private data class Timer(val id: String, val label: String = "", val total: Long, val endsAt: Long? = null, val left: Long? = null, val rings: Boolean = false, val pomodoro: Pomodoro? = null)

  /** The timers that ring for me. Null if there is no answer. */
  suspend fun items(): List<WatchBoard.Item>? {
    val answer = send("GET", "timers")?.let { runCatching { json.decodeFromString<Answer>(it) }.getOrNull() } ?: return null
    return answer.timers.filter { it.rings }.map { t ->
      WatchBoard.Item(t.id, t.label.ifEmpty { Length.short(t.total) }, t.total, t.endsAt, t.left ?: 0, next = t.pomodoro?.startNext)
    }
  }

  /** Where to push when the watch should fetch the timers again. */
  suspend fun register(pushToken: String? = null) {
    if (token == null || FirebaseApp.getApps(app).isEmpty()) return
    val push = pushToken ?: runCatching { FirebaseMessaging.getInstance().token.await() }.getOrNull() ?: return
    val id = app.prefs.getString("deviceId", null) ?: newId().also { app.prefs.edit { putString("deviceId", it) } }
    send("PUT", "devices/$id", buildJsonObject { put("name", "Wear OS watch"); put("platform", "wearos"); put("pushToken", push) }.toString())
  }

  private suspend fun send(method: String, path: String, body: String? = null): String? {
    val token = token ?: return null
    return try { Net.send(method, "${Net.timers}/v1/$path", body, mapOf("authorization" to "Bearer $token")).takeIf { it.status == 200 }?.body } catch (e: IOException) { null }
  }
}
