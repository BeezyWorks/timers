package com.beezyworks.timers

import android.content.Intent
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Pomodoro
import com.beezyworks.timers.shared.newId
import com.beezyworks.timers.shared.now

/**
 * Made-up timers and people, with no server and no alarms, in debug builds:
 * `adb shell am start -n com.beezyworks.timers/.MainActivity --es demo ringing`, with any of the words below. `--es show new`
 * opens a screen, and `manage`, `share`, `offline`, `alarms` or `pushes` among the words shows those.
 */
object Demo {
  var on = false
    private set
  private var words = emptyList<String>()

  fun notice(name: String) = on && name in words

  fun begin(intent: Intent) {
    words = (if (BuildConfig.DEBUG) intent.getStringExtra("demo") else null)?.split(",") ?: return
    on = true
    val ringing = "ringing" in words
    val signedOut = "signedout" in words
    Account.loadDemo(signedOut)
    fun t(label: String, total: Int, left: Double, owner: String = "me", paused: Boolean = false, shared: Boolean = false, rings: Boolean = true, with: List<HouseTimer.Person> = emptyList(), source: String? = null) = HouseTimer(
      newId(), label, owner, shared, total * MINUTE, if (paused) null else now() + (left * MINUTE).toLong(), if (paused) (left * MINUTE).toLong() else null, source, rings,
      (if (rings) listOf(HouseTimer.Person("me")) else emptyList()) + with)
    val dina = HouseTimer.Person("dina", phones = listOf(HouseTimer.Phone("iPhone", true)))
    var list = listOf(
      t("Veggies", 20, if (ringing) -0.1 else 13.4, with = listOf(dina)), t("Rice", 18, 4.2, source = "Tavshil"), t("", 45, 31.5), t("Dough", 90, 62.0, paused = true, shared = true),
      t("Kugel", 60, 48.0, "dina", rings = false, with = listOf(dina)).copy(offeredBy = "dina"), t("Video games", 20, 8.7, "dina", shared = true, rings = false, with = listOf(dina)))
    words.firstOrNull { it.startsWith("pomodoro") }?.let { word ->
      val round = Pomodoro(step = word.drop(8).toIntOrNull() ?: 0)
      list = listOf(t("", 25, if (ringing) -0.1 else 17.3).let { it.at(round, if ("ready" in words) null else it.endsAt) }) + list
    }
    if ("crowd" in words) list = list + List(8) { t(if (it % 2 == 0) "Overnight potato kugel in the bottom oven" else "Eggs", 90, 20.0 + it * 9, with = listOf(dina, HouseTimer.Person("noa"))) }
    if (signedOut) list = list.filter { it.rings }.map { it.copy(owner = "", shared = false, source = null, people = listOf(HouseTimer.Person(""))) }
    if ("empty" in words) list = emptyList()
    TimerStore.loadDemo(list)
  }
}
