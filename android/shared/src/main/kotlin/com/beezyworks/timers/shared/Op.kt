package com.beezyworks.timers.shared

import kotlinx.serialization.Serializable

/** One change, exactly as the server takes it. */
@Serializable
data class Op(
  val op: String,
  val id: String,
  val at: Long = now(),
  val label: String? = null,
  val total: Long? = null,
  val endsAt: Long? = null,
  val left: Long? = null,
  val shared: Boolean? = null,
  val on: Boolean? = null,
  val people: List<String>? = null,
  val person: String? = null,
  val pomodoro: Pomodoro? = null,
  val step: Int? = null,
) {
  /** What the list becomes, before the server has said so. */
  fun applyTo(list: List<HouseTimer>, me: String): List<HouseTimer> {
    if (op == "start") {
      if (list.any { it.id == id }) return list
      return list + HouseTimer(
        id = id, label = label ?: "", owner = me, shared = shared ?: false, total = total ?: 0, endsAt = endsAt,
        people = (listOf(me) + people.orEmpty()).map { HouseTimer.Person(it) }, pomodoro = pomodoro,
      )
    }
    val t = list.find { it.id == id } ?: return list
    fun HouseTimer.with(person: String) = if (people.any { it.id == person }) this else copy(people = people + HouseTimer.Person(person))
    // Null when it is gone.
    val new: HouseTimer? = when (op) {
      "time" -> t.copy(total = total ?: t.total, endsAt = endsAt, left = left)
      "next" -> t.pomodoro?.let { round -> t.at(round.copy(step = step ?: return list), endsAt).let { n -> n.copy(rings = n.people.any { it.id == me }) } } ?: t
      "label" -> t.copy(label = label ?: "")
      "share" -> t.copy(shared = shared ?: false)
      "push" -> t.with(person ?: return list)
      "ring" -> {
        val yes = on ?: false
        val n = t.copy(rings = yes, offeredBy = null).let { if (yes) it.with(me) else it.copy(people = it.people.filter { p -> p.id != me }) }
        n.takeUnless { !it.shared && (it.people.isEmpty() || !it.rings) }
      }
      "dismiss" ->
        if (t.people.all { it.id == me || it.dismissed }) t.waitingForNext()
        else t.copy(rings = false, people = t.people.map { if (it.id == me) it.copy(dismissed = true) else it })
      else -> null
    }
    return list.mapNotNull { if (it.id == id) new else it }
  }
}
