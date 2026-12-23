package com.beezyworks.timers

import android.net.Uri
import com.beezyworks.timers.shared.Net
import com.beezyworks.timers.shared.SharedTimer
import com.beezyworks.timers.shared.json
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.serializer
import java.io.IOException

@Serializable
data class Me(val user: User, val household: Household, val devices: List<Device>) {
  @Serializable data class User(val id: String, val name: String)
  @Serializable data class Member(val id: String, val name: String)
  @Serializable data class Household(val id: String, val members: List<Member>)
  @Serializable data class Device(val id: String, val name: String, val platform: String, val canPush: Boolean)
}
@Serializable data class Invite(val code: String, val url: String, val expiresAt: Long)
@Serializable data class InvitePreview(val invitedBy: String, val alreadyMember: Boolean, val leaving: List<String>)

/** Something to show the person, in plain words. `status` is the server's, or 0 if this isn't an answer from it. */
class Problem(override val message: String, val status: Int = 0) : Exception(message) {
  val signedOut get() = status == 401
}

/** What to say about anything that went wrong. */
val Throwable.words: String get() = when (this) {
  is Problem -> message
  is GuestLink.Failure -> message
  is IOException -> "Can’t reach the server. Check your signal and try again."
  else -> "Something went wrong. Try again."
}

/** The timer server and the Baderech accounts server. */
object Server {
  const val SCHEME = "baderechtimers"

  @Serializable private data class Failure(val message: String? = null)

  suspend inline fun <reified T> call(method: String, path: String, token: String?, body: String? = null, device: String? = null): T =
    call(serializer<T>(), method, path, token, body, device)

  suspend fun <T> call(type: KSerializer<T>, method: String, path: String, token: String?, body: String?, device: String?): T {
    val answer = Net.send(method, "${Net.timers}/v1/$path", body, mapOf("authorization" to token?.let { "Bearer $it" }, "x-device" to device))
    if (answer.status != 200) {
      val message = runCatching { json.decodeFromString<Failure>(answer.body).message }.getOrNull()
      throw Problem(message ?: "The timer server isn’t answering.", answer.status)
    }
    return read(type, answer.body)
  }

  // Accounts. Each returns the token to keep.

  suspend fun signIn(email: String, password: String) = accountToken(
    "sign-in/email", buildJsonObject { put("email", email); put("password", password) }, "Wrong email or password.")

  /** Google and Apple sign in through the browser, which comes back to the app with a one-time code. */
  fun signInPage(provider: String): Uri =
    Uri.parse("${Net.accounts}/start/$provider").buildUpon().appendQueryParameter("return", "$SCHEME://account/callback").build()

  suspend fun finishSignIn(callback: Uri): String {
    val code = callback.getQueryParameter("ott") ?: throw Problem("Sign-in didn’t finish. Please try again.")
    return accountToken("one-time-token/verify", buildJsonObject { put("token", code) }, "That sign-in took too long. Please try again.")
  }

  suspend fun signOut(token: String) {
    runCatching { Net.send("POST", "${Net.accounts}/api/auth/sign-out", "{}", mapOf("authorization" to "Bearer $token")) }
  }

  private suspend fun accountToken(path: String, body: JsonObject, failure: String): String {
    val answer = Net.send("POST", "${Net.accounts}/api/auth/$path", body.toString())
    if (answer.status == 200 && answer.token != null) return answer.token!!
    throw Problem(if (answer.status >= 500) "Sign-in isn’t answering. Try again in a minute." else failure)
  }
}

private fun <T> read(type: KSerializer<T>, text: String): T =
  try { json.decodeFromString(type, text) } catch (e: IllegalArgumentException) { throw Problem("The server’s answer wasn’t understood.") }

/** Timer links, `https://timers.baderech.app/t/CODE`. They need no account: a phone joins with a random id of its own. */
object GuestLink {
  sealed class Failure(override val message: String) : Exception(message)
  /** Cancelled, or long over. */
  class Over : Failure("This timer is over.")
  /** Its owner stopped their own ring. It may go on ringing here. */
  class Rang : Failure("This timer is over.")
  class Full : Failure("Too many people already have this timer.")
  class Unreachable : Failure("The timer server isn’t answering. Check your signal and try again.")

  private val id get() = lastingId("guest")

  /** The code in a link, or null if it is some other link. */
  fun code(url: Uri): String? = codeAfter("t", url)

  suspend fun look(code: String) = timer("GET", code)
  /** The same, for a phone that has joined. */
  suspend fun refresh(code: String) = timer("GET", "$code/guests/$id")
  /** Safe to repeat, as when the push token arrives later. */
  suspend fun join(code: String, pushToken: String?) = timer("PUT", "$code/guests/$id", buildJsonObject {
    if (pushToken != null) put("pushToken", pushToken)
    put("clip", false)
    put("android", true)
  }.toString())
  suspend fun leave(code: String) { runCatching { call("DELETE", "$code/guests/$id") } }

  private suspend fun timer(method: String, path: String, body: String? = null) = read(serializer<SharedTimer>(), call(method, path, body))

  private suspend fun call(method: String, path: String, body: String? = null): String {
    val answer = try { Net.send(method, "${Net.timers}/v1/shared/$path", body) } catch (e: IOException) { throw Unreachable() }
    return when (answer.status) {
      200 -> answer.body
      404 -> throw Over()
      410 -> throw Rang()
      409 -> throw Full()
      else -> throw Unreachable()
    }
  }
}

/** `CODE` in `https://timers.baderech.app/word/CODE` or `baderechtimers://word/CODE`. */
fun codeAfter(word: String, url: Uri): String? {
  val parts = (if (url.scheme == Server.SCHEME) listOf(url.host ?: "") else emptyList()) + url.pathSegments
  return if (parts.size == 2 && parts[0] == word) cleanCode(parts[1]) else null
}

/** A code as typed or pasted, without dashes and spaces. Null unless it could be one. */
fun cleanCode(code: String): String? = code.uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }.takeIf { it.length == 12 }
