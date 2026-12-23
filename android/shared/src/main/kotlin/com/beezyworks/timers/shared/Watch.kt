package com.beezyworks.timers.shared

import kotlinx.serialization.Serializable
import kotlin.math.abs

/** What the phone tells the watch: the timers that ring for me, and the presets. */
@Serializable
data class WatchBoard(
  val items: List<Item> = emptyList(),
  val presets: List<Preset> = emptyList(),
  /** What the phone is ringing for right now, so the watch buzzes along. */
  val ringing: List<Item> = emptyList(),
  /** Vibrate without a sound. */
  val quiet: Boolean = false,
) {
  @Serializable
  data class Item(
    val id: String,
    val title: String,
    val total: Long,
    /** Null while paused. */
    val end: Long? = null,
    val left: Long = 0,
    /** Who else it still rings for. */
    val others: List<String> = emptyList(),
    /** It came by a link: only Stop. */
    val guest: Boolean = false,
    /** The button for the next round, if it is a Pomodoro. */
    val next: String? = null,
  ) {
    fun remaining(at: Long = now()) = maxOf(0, end?.minus(at) ?: left)
    fun fraction(at: Long = now()) = if (total > 0) minOf(1f, remaining(at).toFloat() / total) else 0f
    fun isOver(at: Long = now()) = end != null && end <= at
  }
  @Serializable data class Preset(val id: String, val title: String, val length: Long)
}

/** What the watch asks the phone to do. */
@Serializable
data class WatchAsk(
  val what: What,
  val id: String = "",
  val title: String = "",
  /** A length or, for a claim, the end time. */
  val ms: Long = 0,
  /** A slow connection can deliver one after the watch has said it failed, so an old one must not be carried out. */
  val at: Long = now(),
) {
  enum class What {
    LOOK, START,
    /** The watch has set its own alarm for this end time, so the phone can hold back. */
    CLAIM,
    /** The watch can't ring this one after all. */
    RELEASE,
    PAUSE, RESUME, ADD, NEXT, DISMISS, CANCEL,
  }

  val isStale get() = abs(now() - at) > PATIENCE

  companion object { const val PATIENCE = 10_000L }
}

@Serializable
data class WatchAnswer(
  val board: WatchBoard,
  /** Why it couldn't be done. */
  val problem: String? = null,
  /** The sign-in, so the watch can tell the server itself when a timer is stopped. Null when signed out. */
  val token: String? = null,
)

/** Where phone and watch leave things for each other. */
object WatchPaths {
  const val ASK = "/ask"
  const val BOARD = "/board"
}
