package com.beezyworks.timers.shared

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TimerTest {
  private val end = now() + 10 * MINUTE
  private fun start(people: List<String> = emptyList(), pomodoro: Pomodoro? = null, shared: Boolean = false) =
    Op("start", "A", label = "Rice", total = 10 * MINUTE, endsAt = end, shared = shared, people = people, pomodoro = pomodoro)
  private fun List<HouseTimer>.after(op: Op) = op.applyTo(this, "me")
  private fun started(people: List<String> = emptyList(), pomodoro: Pomodoro? = null, shared: Boolean = false) =
    emptyList<HouseTimer>().after(start(people, pomodoro, shared))

  @Test fun `a start counts once`() = assertEquals(1, started().after(start()).size)

  @Test fun `pause and resume`() {
    val paused = started().after(Op("time", "A", total = 10 * MINUTE, left = 5 * MINUTE)).single()
    assertTrue(paused.isPaused)
    assertEquals(5 * MINUTE, paused.remaining())
  }

  @Test fun `stopping mine ends it only if nobody else has it`() {
    assertEquals(emptyList<HouseTimer>(), started().after(Op("dismiss", "A", endsAt = end)))
    val theirs = started(listOf("dina")).after(Op("dismiss", "A", endsAt = end)).single()
    assertFalse(theirs.rings)
    assertEquals(listOf(true, false), theirs.people.map { it.dismissed })
  }

  @Test fun `turning off mine hides a private one and keeps a shared one`() {
    assertTrue(started(listOf("dina")).after(Op("ring", "A", on = false)).isEmpty())
    val kept = started(shared = true).after(Op("ring", "A", on = false)).single()
    assertTrue(kept.after(Op("ring", "A", on = true)).single().rings)
  }

  private fun HouseTimer.after(op: Op) = listOf(this).after(op)

  @Test fun `a Pomodoro waits after each round, and ends after the long break`() {
    val round = Pomodoro(rounds = 2)
    val ready = started(pomodoro = round).after(Op("dismiss", "A", endsAt = end)).single()
    assertTrue(ready.isReady)
    assertEquals("Break, 1 of 2", ready.label)
    val going = ready.after(Op("next", "A", step = 3, endsAt = end)).single()
    assertEquals("Long break" to 15 * MINUTE, going.label to going.total)
    assertTrue(going.after(Op("dismiss", "A", endsAt = end)).isEmpty())
    assertEquals(0, going.pomodoro!!.next.step)
  }

  @Test fun `lengths in digits and words`() {
    assertEquals("4:12", Length.clock(252_000))
    assertEquals("4:12", Length.clock(251_100))
    assertEquals("0:00", Length.clock(40))
    assertEquals("1:02:00", Length.clock(62 * MINUTE))
    assertEquals("−0:03", Length.since(1_000, 4_000))
    assertEquals("1 hr 30 min", Length.short(90 * MINUTE))
    assertEquals("1 minute 5 seconds", Length.spoken(65_000))
    assertEquals("Dina, Noa and Gil", listOf("Dina", "Noa", "Gil").andList())
  }

  @Test fun `sends only what an op has, and reads what the server says`() {
    val sent = json.encodeToString(Op.serializer(), Op("cancel", "A", at = 1))
    assertEquals("""{"op":"cancel","id":"A","at":1}""", sent)
    val t = json.decodeFromString<HouseTimer>(
      """{"id":"A","label":"","owner":"x","shared":false,"total":600000,"endsAt":null,"left":5000,"source":null,"pomodoro":null,
        "rings":true,"offeredBy":null,"asked":[],"guests":0,"people":[{"id":"x","dismissed":false,"phones":[{"name":"iPhone","isSet":true}]}],"new":1}""")
    assertEquals("10 min", t.title)
  }
}
