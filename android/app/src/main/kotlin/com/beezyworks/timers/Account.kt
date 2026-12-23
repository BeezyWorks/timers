package com.beezyworks.timers

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.beezyworks.timers.shared.json
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.tasks.await
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Who is signed in, their household, and this phone's place in it. Main thread only. */
object Account {
  var me: Me? by mutableStateOf(read())
    private set
  /** An invite that was opened, waiting for sign-in or for a yes. */
  var invite: String? by mutableStateOf(null)
  /** The browser came back from signing in. The sign-in screen shows how it went. */
  var signingIn by mutableStateOf(false)
    private set
  var signInProblem: String? by mutableStateOf(null)

  var pushToken: String? = null
    private set
  val deviceId get() = lastingId("device")
  val isSignedIn get() = me != null

  /** Out of reach until the phone is first unlocked, and never in a backup: after a reinstall, start signed out. */
  val token: String? get() = if (app.isUnlocked) app.getSharedPreferences("account", Context.MODE_PRIVATE).getString("token", null) else null
  private fun keepToken(token: String?) = app.getSharedPreferences("account", Context.MODE_PRIVATE).edit(commit = true) { putString("token", token) }

  private fun read(): Me? = app.prefs.getString("me", null)?.let { runCatching { json.decodeFromString<Me>(it) }.getOrNull() }

  suspend fun signIn(token: String) {
    val me: Me = Server.call("GET", "me", token)
    keepToken(token)
    keep(me)
    TimerStore.signedIn()
    saveDevice()
  }

  /** Runs a sign-in from start to end, wherever it was started from. */
  fun signInWith(token: suspend () -> String) {
    if (signingIn) return
    signingIn = true
    signInProblem = null
    scope.launchSafely({ signInProblem = it.words }, { signingIn = false }) { signIn(token()) }
  }

  suspend fun signOut() {
    val token = token ?: return forget()
    runCatching { Server.call<Me>("DELETE", "devices/$deviceId", token) }
    Server.signOut(token)
    forget()
  }

  /** Deletes the Baderech account and what the timer server keeps. What rings here keeps ringing, as after signing out. */
  suspend fun delete() {
    call<JsonObject>("DELETE", "me")
    forget()
  }

  suspend fun refresh() = keep(call("GET", "me"))
  suspend fun leaveHousehold() = keep(call("POST", "household/leave"))
  suspend fun newInvite(): Invite = call("POST", "invites")
  suspend fun preview(code: String): InvitePreview = call("GET", "invites/$code")
  suspend fun accept(code: String) = keep(call("POST", "invites/$code/accept"))

  /** Asks Google for this phone's push address and tells the server. At every launch, so a missed one fixes itself. */
  suspend fun findPushToken() {
    // No Firebase config in this build, or no Google services on this phone.
    if (FirebaseApp.getApps(app).isEmpty()) return saveDevice()
    val token = runCatching { FirebaseMessaging.getInstance().token.await() }.getOrNull() ?: return saveDevice()
    gotPushToken(token)
  }

  suspend fun gotPushToken(token: String) {
    val new = token != pushToken
    pushToken = token
    if (new) TimerStore.rejoin()
    saveDevice()
  }

  private suspend fun saveDevice() {
    val token = token ?: return
    val body = buildJsonObject {
      put("name", "Android $kind")
      put("platform", "android")
      pushToken?.let { put("pushToken", it) }
    }
    runCatching { Server.call<Me>("PUT", "devices/$deviceId", token, body.toString()) }.onSuccess { if (token == this.token) keep(it) }
  }

  private suspend inline fun <reified T> call(method: String, path: String): T {
    val token = token ?: throw Problem("Please sign in.", 401)
    try { return Server.call(method, path, token) } catch (e: Problem) {
      // Only if it is still the same sign-in: an old request must not sign out a new one.
      if (e.signedOut && token == this.token) forget()
      throw e
    }
  }

  private fun keep(me: Me) {
    this.me = me
    app.prefs.edit { putString("me", json.encodeToString(me)) }
  }

  private fun forget() {
    keepToken(null)
    me = null
    app.prefs.edit { remove("me") }
    TimerStore.signedOut()
  }

  fun loadDemo(signedOut: Boolean) {
    me = if (signedOut) null else Me(
      Me.User("me", "Ari"), Me.Household("h", listOf(Me.Member("me", "Ari"), Me.Member("dina", "Dina"), Me.Member("noa", "Noa"))),
      listOf(Me.Device(deviceId, "Android $kind", "android", true), Me.Device("x", "iPad", "ios", true)))
  }
}
