package com.beezyworks.timers.shared

import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Plain requests. No cookies: the token is the only sign-in, so a stale cookie can never act as someone else. */
object Net {
  /** Debug builds can point both at a server on this computer. */
  var timers = "https://timers.baderech.app"
  var accounts = "https://auth.baderech.app"

  class Answer(val status: Int, val body: String, val token: String?)

  private val client = OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build()

  /** Throws IOException if there is no answer. */
  suspend fun send(method: String, url: String, body: String? = null, headers: Map<String, String?> = emptyMap()): Answer {
    val request = Request.Builder().url(url).method(method, (body ?: if (method in listOf("POST", "PUT")) "" else null)?.toRequestBody("application/json".toMediaType()))
    for ((name, value) in headers) if (value != null) request.header(name, value)
    val call = client.newCall(request.build())
    return suspendCancellableCoroutine { go ->
      go.invokeOnCancellation { call.cancel() }
      call.enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) { if (go.isActive) go.resumeWithException(e) }
        override fun onResponse(call: Call, response: Response) {
          try {
            val answer = response.use { Answer(it.code, it.body.string(), it.header("set-auth-token")) }
            if (go.isActive) go.resume(answer)
          } catch (e: IOException) { if (go.isActive) go.resumeWithException(e) }
        }
      })
    }
  }
}
