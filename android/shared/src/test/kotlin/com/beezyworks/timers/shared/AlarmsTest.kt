package com.beezyworks.timers.shared

import com.beezyworks.timers.shared.Entry.State.COUNTING
import com.beezyworks.timers.shared.Entry.State.OFF
import com.beezyworks.timers.shared.Entry.State.PAUSED
import com.beezyworks.timers.shared.Entry.State.RINGING
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AlarmsTest {
  private val t0 = 1_800_000_000_000
  private val wish = Wish("A", "Rice", 10 * MINUTE, endsAt = t0 + 10 * MINUTE)
  private fun decide(old: Entry?, wish: Wish, seq: Int?, now: Long = t0) = Alarms.decide(old, wish, seq, now)
  private val running = decide(null, wish, 5)!!

  @Test fun `sets, moves, pauses and stops`() {
    assertEquals(COUNTING to wish.endsAt, running.state to running.rings)
    val moved = decide(running, wish.copy(endsAt = t0 + 12 * MINUTE), null)!!
    assertEquals(t0 + 12 * MINUTE, moved.rings)
    assertEquals(5, moved.seq)
    val paused = decide(moved, wish.copy(endsAt = null, left = MINUTE), 6)!!
    assertEquals(PAUSED, paused.state)
    assertEquals(OFF, decide(paused, Wish.off("A"), null)!!.state)
  }

  @Test fun `ignores news older than what it has`() {
    assertNull(decide(running, Wish.off("A"), 4))
    assertEquals(OFF, decide(running, Wish.off("A"), 5)!!.state)
  }

  @Test fun `shows nothing for a pause it never saw running, a guest's pause, or the next round waiting`() {
    val pause = wish.copy(endsAt = null, left = MINUTE)
    assertEquals(OFF, decide(null, pause, 1)!!.state)
    assertEquals(OFF, decide(running, pause.copy(guest = true), 6)!!.state)
    val focus = decide(null, wish.copy(pomodoro = Pomodoro()), 1)!!
    assertEquals(OFF, decide(focus, pause.copy(pomodoro = Pomodoro(step = 1)), 2)!!.state)
  }

  @Test fun `doesn't start an alarm late, and leaves a ringing one alone`() {
    val after = t0 + 11 * MINUTE
    assertEquals(OFF, decide(null, wish, 5, after)!!.state)
    val ringing = Alarms.due(running, wish.endsAt!!)
    assertEquals(RINGING, ringing.state)
    assertEquals(RINGING, decide(ringing, wish.copy(label = "Brown rice"), 6, after)!!.state)
    assertEquals(COUNTING, decide(ringing, wish.copy(endsAt = after + MINUTE), null, after)!!.state)
    // A moment before it goes off it stays set.
    assertEquals(COUNTING, decide(running, wish, 6, wish.endsAt!! - 100)!!.state)
  }

  @Test fun `holds back a minute for the watch, until the timer moves`() {
    val claimed = decide(running.copy(watch = wish.endsAt), wish, null)!!
    assertEquals(wish.endsAt!! + MINUTE, claimed.rings)
    assertEquals(t0 + 20 * MINUTE, decide(claimed, wish.copy(endsAt = t0 + 20 * MINUTE), 6)!!.rings)
    // Given back at the very end, it rings at once.
    assertEquals(RINGING, decide(claimed.copy(watch = null), wish, null, wish.endsAt!! + 200)!!.state)
    // Nothing the server says rings the phone while the watch does.
    assertNull(Alarms.bell(claimed, wish, 9, wish.endsAt!!))
  }

  @Test fun `rings after a restart, but not after an hour`() {
    assertEquals(COUNTING, Alarms.due(running, t0 + MINUTE).state)
    assertEquals(RINGING, Alarms.due(running, wish.endsAt!! + 30 * MINUTE).state)
    assertEquals(OFF, Alarms.due(running, wish.endsAt!! + 61 * MINUTE).state)
  }

  @Test fun `takes the server's bell only if it isn't dealt with`() {
    val end = wish.endsAt!!
    assertEquals(RINGING, Alarms.bell(running, wish, 5, end + 300)!!.state)
    assertEquals(RINGING, Alarms.bell(null, wish, 5, end + 300)!!.state)
    val ringing = Alarms.due(running, end)
    assertNull(Alarms.bell(ringing, wish, 5, end + 300))
    assertNull(Alarms.bell(decide(ringing, Wish.off("A"), null, end + 100), wish, 5, end + 300))
    assertNull(Alarms.bell(running, wish, 5, end + 2 * HOUR))
  }

  @Test fun `matches everything, but not against newer news`() {
    val book = mapOf("A" to running, "B" to running.copy(wish = wish.copy(id = "B"), seq = 9))
    val new = Alarms.match(book, emptyList(), 7, emptyList(), t0)
    assertEquals(listOf(OFF, COUNTING), listOf(new["A"]!!.state, new["B"]!!.state))
    assertEquals(OFF, Alarms.match(book, emptyList(), null, emptyList(), t0)["B"]!!.state)
    val guest = wish.copy(id = "G", guest = true)
    assertEquals(COUNTING, Alarms.match(book, emptyList(), 7, listOf(guest to 1), t0)["G"]!!.state)
  }
}
