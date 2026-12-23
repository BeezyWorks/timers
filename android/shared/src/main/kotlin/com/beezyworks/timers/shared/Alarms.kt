package com.beezyworks.timers.shared

import kotlinx.serialization.Serializable
import kotlin.math.abs

/** What this phone's alarm for one timer should be. */
@Serializable
data class Wish(
  val id: String,
  val label: String = "",
  val total: Long = 0,
  /** Null while paused. */
  val endsAt: Long? = null,
  val left: Long? = null,
  /** False when it shouldn't ring here: cancelled, dismissed, or not mine. */
  val on: Boolean = true,
  /** It rings for someone else too, so the second button is Stop all. */
  val others: Boolean = false,
  /** It came by a link, so there is nothing to change: only Stop. */
  val guest: Boolean = false,
  /** With this the second button starts the next round. */
  val pomodoro: Pomodoro? = null,
) {
  val title get() = label.ifEmpty { "Timer" }

  companion object { fun off(id: String) = Wish(id, on = false) }
}

/** What this phone has done about one timer. */
@Serializable
data class Entry(
  val wish: Wish,
  /** The newest server change it has seen. */
  val seq: Int = 0,
  val touched: Long = 0,
  val state: State = State.OFF,
  /** When the alarm is set for, while counting. */
  val rings: Long? = null,
  /** The end time the watch has said it will ring for. If the timer moves, this no longer matches and the phone rings on time. */
  val watch: Long? = null,
) {
  enum class State { OFF, COUNTING, PAUSED, RINGING }

  /** The watch rings first, and the phone a minute later. */
  val watchRings get() = watch != null && wish.endsAt != null && abs(watch - wish.endsAt) < 1000
}

/** The rules of the alarms, apart from anything that sets them. Android's own list can't be read, so this is what is true. */
object Alarms {
  /** How long the watch rings alone. */
  const val HEAD_START = MINUTE
  /** A ring nobody answers is over after this, as on the server. */
  const val RING_FOR = HOUR

  /** What to do about a wish. `seq` is the server's change number, or null for something done here just now. Null: old news. */
  fun decide(old: Entry?, wish: Wish, seq: Int?, now: Long): Entry? {
    if (seq != null && old != null && seq < old.seq) return null
    val entry = Entry(wish, seq ?: old?.seq ?: 0, now, watch = old?.watch)
    // The end is kept, so that a late "time's up" can tell this ring was dealt with.
    if (!wish.on) return entry.copy(wish = wish.copy(endsAt = wish.endsAt ?: old?.wish?.endsAt))
    if (wish.endsAt == null) {
      // If it never ran here there is nothing to pause. A guest can't resume it, and an earlier round has the wrong name.
      val here = old != null && old.state in listOf(Entry.State.COUNTING, Entry.State.PAUSED) && old.wish.pomodoro == wish.pomodoro
      return if (here && !wish.guest) entry.copy(state = Entry.State.PAUSED) else entry
    }
    val at = wish.endsAt + if (entry.watchRings) HEAD_START else 0
    if (at - now > 500) return entry.copy(state = Entry.State.COUNTING, rings = at)
    return when {
      // Already over: leave a ringing alarm alone, and don't start one late.
      old?.state == Entry.State.RINGING -> entry.copy(state = Entry.State.RINGING)
      old?.state != Entry.State.COUNTING || old.wish.endsAt != wish.endsAt -> entry
      // The watch gave it back just as it ended: ring now, not at the later time.
      old.rings!! > at + 500 -> entry.copy(state = Entry.State.RINGING)
      // The alarm is about to go off.
      else -> entry.copy(state = Entry.State.COUNTING, rings = at)
    }
  }

  /** The alarm went off, or the phone was restarted after it should have. */
  fun due(old: Entry, now: Long): Entry = when {
    old.state != Entry.State.COUNTING || old.rings!! > now + 1000 -> old
    now - (old.wish.endsAt ?: 0) > RING_FOR -> old.copy(state = Entry.State.OFF, rings = null)
    else -> old.copy(state = Entry.State.RINGING, rings = null)
  }

  /**
   * The server says time's up. A second bell, in case the alarm is late or this phone never heard of the timer. Null if
   * there is nothing to do: it is ringing, it was stopped here, or the watch is ringing.
   */
  fun bell(old: Entry?, wish: Wish, seq: Int, now: Long): Entry? {
    val ends = wish.endsAt ?: return null
    if (now - ends > RING_FOR || ends - now > MINUTE) return null
    val same = old != null && abs((old.wish.endsAt ?: 0) - ends) < 1000
    if (old != null && (old.seq > seq || same && (old.state != Entry.State.COUNTING || old.watchRings))) return null
    return Entry(wish, seq, now, Entry.State.RINGING)
  }

  /** The whole book, made to match everything the app knows as of change `seq`, or for certain if null. Guests' timers count their own changes. */
  fun match(book: Map<String, Entry>, wishes: List<Wish>, seq: Int?, guests: List<Pair<Wish, Int>>, now: Long): Map<String, Entry> {
    val new = book.toMutableMap()
    for ((wish, n) in wishes.map { it to seq } + guests) decide(book[wish.id], wish, n, now)?.let { new[wish.id] = it }
    val wanted = wishes.map { it.id } + guests.map { it.first.id }
    for ((id, entry) in book) {
      if (id in wanted || entry.state == Entry.State.OFF) continue
      // Unless a push has told this phone about it since.
      if (seq != null && entry.seq > seq) continue
      new[id] = entry.copy(state = Entry.State.OFF, rings = null, touched = now)
    }
    return new
  }
}
