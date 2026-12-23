package com.beezyworks.timers.shared

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.util.UUID

const val SECOND = 1_000L
const val MINUTE = 60_000L
const val HOUR = 3_600_000L

/** Times are milliseconds everywhere, as the server sends them. */
val json = Json {
  ignoreUnknownKeys = true
  // The server takes a missing field for "no", but not a null.
  explicitNulls = false
  encodeDefaults = true
  coerceInputValues = true
}

fun now() = System.currentTimeMillis()

/** As iOS writes them, and as the server keeps them. */
fun newId() = UUID.randomUUID().toString().uppercase()

/** A timer as the server describes it. */
@Serializable
data class HouseTimer(
  val id: String,
  val label: String,
  val owner: String,
  /** Everyone in the household can see it. */
  val shared: Boolean = false,
  val total: Long,
  /** When it rings. Null while paused. */
  val endsAt: Long? = null,
  /** What was left when it was paused. */
  val left: Long? = null,
  /** The app that made it, like "Tavshil". */
  val source: String? = null,
  /** It rings for me. */
  val rings: Boolean = true,
  /** Everyone it rings for. */
  val people: List<Person> = emptyList(),
  /** Who wants to share it with me, until I answer. It doesn't ring here before that. */
  val offeredBy: String? = null,
  /** Everyone who hasn't answered yet. */
  val asked: List<String> = emptyList(),
  /** How many phones outside the household have it, by its link. */
  val guests: Int = 0,
  /** Who sent me its link, if it came by one. Then it isn't mine to change, only to stop here. */
  val linkFrom: String? = null,
  /** Its rounds, if it is a Pomodoro. Then `label` and `total` are the round's. */
  val pomodoro: Pomodoro? = null,
) {
  @Serializable data class Phone(val name: String, val isSet: Boolean)
  @Serializable data class Person(
    val id: String,
    val dismissed: Boolean = false,
    /** Phones it was pushed to, and whether each has set its alarm. */
    val phones: List<Phone> = emptyList(),
  )

  val isPaused get() = endsAt == null
  /** A Pomodoro between rounds: the next one is ready to start. */
  val isReady get() = pomodoro != null && isPaused && left == total
  val title get() = label.ifEmpty { Length.short(total) }
  fun remaining(at: Long = now()): Long = maxOf(0, endsAt?.minus(at) ?: left ?: 0)
  fun isOver(at: Long = now()): Boolean = endsAt != null && endsAt <= at
  /** 1 when full, 0 when over. */
  fun fraction(at: Long = now()): Float = if (total > 0) minOf(1f, remaining(at).toFloat() / total) else 0f
  /** Whether this person has been asked and hasn't answered. */
  fun isAsking(person: String) = person in asked

  /** At a round, running until `endsAt` or, with null, ready to start. */
  fun at(round: Pomodoro, endsAt: Long?) = copy(
    pomodoro = round, label = round.label, total = round.length, endsAt = endsAt, left = if (endsAt == null) round.length else null,
    people = people.map { it.copy(dismissed = false) },
  )

  /** Its ring is over. Null if there is no round after it, so the timer is over too. */
  fun waitingForNext(): HouseTimer? = pomodoro?.takeIf { !it.isLast }?.let { at(it.next, null) }

  companion object {
    /** One that came by a link, as if it were from the household. */
    fun of(shared: SharedTimer) = with(shared.timer) {
      HouseTimer(id = id, label = label, owner = "link", total = total, endsAt = endsAt, left = left, linkFrom = shared.from)
    }
  }
}

/** A timer from outside the household, as its link shows it. */
@Serializable
data class SharedTimer(
  val seq: Int,
  /** Who sent the link. */
  val from: String,
  val timer: Details,
) {
  @Serializable data class Details(val id: String, val label: String, val total: Long, val endsAt: Long? = null, val left: Long? = null)
}

/**
 * Rounds of focus with a break after each, the last one long. A Pomodoro is one timer that goes from round to round.
 * The server has the same in `pomodoro.ts`, and iOS in `Pomodoro.swift`.
 */
@Serializable
data class Pomodoro(
  val focus: Long = 25 * MINUTE,
  val short: Long = 5 * MINUTE,
  val long: Long = 15 * MINUTE,
  val rounds: Int = 4,
  /** Even while focusing, odd on a break: 0 is the first focus, `rounds * 2 - 1` the long break. */
  val step: Int = 0,
) {
  val isFocus get() = step % 2 == 0
  val isLast get() = step == rounds * 2 - 1
  val length get() = if (isFocus) focus else if (isLast) long else short
  /** After the long break it starts over. */
  val next get() = copy(step = if (isLast) 0 else step + 1)
  /** The timer's name, so whatever shows a timer shows the round. */
  val label: String get() {
    if (isLast) return "Long break"
    val name = if (isFocus) "Focus" else "Break"
    return if (rounds == 1) name else "$name, ${step / 2 + 1} of $rounds"
  }
  /** The button that goes on to the next round. */
  val startNext get() = if (next.isFocus) "Start focus" else "Start break"
  /** 25/5 min */
  val lengths get() = "${focus / MINUTE}/${short / MINUTE} min"
}

object Length {
  /** 4:12 or 1:02:00, reaching 0:00 just as it rings. */
  fun clock(ms: Long): String = digits((maxOf(0, ms) - 50 + 999).coerceAtLeast(0) / 1000)
  /** How long ago it rang. */
  fun since(end: Long?, at: Long): String = "−" + digits((maxOf(0, at - (end ?: at)) + 50) / 1000)
  private fun digits(s: Long) =
    if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)

  /** 18 min, or 1 hr 30 min */
  fun short(ms: Long) = words(ms) { n, unit -> "$n " + mapOf("hour" to "hr", "minute" to "min", "second" to "sec")[unit] }
  /** 18 minutes */
  fun spoken(ms: Long) = words(ms) { n, unit -> "$n $unit" + if (n == 1L) "" else "s" }
  private fun words(ms: Long, part: (Long, String) -> String): String {
    val s = (ms + 500) / 1000
    val parts = listOf(s / 3600 to "hour", s / 60 % 60 to "minute", s % 60 to "second").filter { it.first > 0 }
    return if (parts.isEmpty()) part(0, "second") else parts.joinToString(" ") { part(it.first, it.second) }
  }
}

/** "Dina, Noa and Gil" */
fun List<String>.andList() = if (size < 2) firstOrNull() ?: "" else dropLast(1).joinToString(", ") + " and " + last()
