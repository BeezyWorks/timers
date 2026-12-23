package com.beezyworks.timers

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Pomodoro
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState

/** The one-tap timers: add, change, drag into order. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Presets(back: () -> Unit, go: (String) -> Unit) {
  val saved = TimerStore.settings.presets
  var list by remember(saved) { mutableStateOf(saved) }
  val save = { new: List<Preset> -> TimerStore.save(TimerStore.settings.copy(presets = new)) }
  val state = rememberLazyListState()
  val drag = rememberReorderableLazyListState(state) { from, to ->
    val (a, b) = list.indexOfFirst { it.id == from.key } to list.indexOfFirst { it.id == to.key }
    if (a >= 0 && b >= 0) list = list.toMutableList().apply { add(b, removeAt(a)) }
  }
  Scaffold(topBar = { TopAppBar({ Text("Presets") }, navigationIcon = { BackButton(back) }) }) { inside ->
    Box(Modifier.padding(inside).fillMaxWidth(), Alignment.TopCenter) {
      LazyColumn(Modifier.widthIn(max = 640.dp), state, PaddingValues(16.dp, 4.dp, 16.dp, 32.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        items(list, { it.id }) { p ->
          ReorderableItem(drag, p.id) { held ->
            fun moved(by: Int): Boolean {
              val i = list.indexOf(p)
              if (i + by !in list.indices) return false
              save(list.toMutableList().apply { add(i + by, removeAt(i)) })
              return true
            }
            Surface({ go("preset/${p.id}") }, Modifier.fillMaxWidth().semantics {
              customActions = listOf(CustomAccessibilityAction("Move up") { moved(-1) }, CustomAccessibilityAction("Move down") { moved(1) })
            }, shape = RoundedCornerShape(16.dp), color = if (held) MaterialTheme.colorScheme.surfaceContainerHighest else MaterialTheme.colorScheme.surfaceContainer) {
              Row(Modifier.heightIn(min = 60.dp).padding(start = 16.dp, end = 4.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                Text(p.label, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                Text(Length.short(p.total), color = MaterialTheme.colorScheme.onSurfaceVariant)
                IconButton({}, Modifier.draggableHandle(onDragStopped = { if (list != saved) save(list) }).clearAndSetSemantics {}) { Symbol(R.drawable.ic_drag_handle, tint = MaterialTheme.colorScheme.onSurfaceVariant) }
              }
            }
          }
        }
        item("more") {
          Column(Modifier.padding(top = if (list.isEmpty()) 0.dp else 12.dp), Arrangement.spacedBy(20.dp)) {
            Group { Tap("Add a preset", R.drawable.ic_add) { go("preset/new") } }
            Surface({ go("pomodoro") }, Modifier.fillMaxWidth(), shape = RoundedCornerShape(20.dp), color = MaterialTheme.colorScheme.surfaceContainer) { Line("Pomodoro", TimerStore.settings.pomodoro.lengths) }
          }
        }
      }
    }
  }
}

@Composable
fun PresetEditor(id: String, back: () -> Unit) {
  val old = remember { TimerStore.settings.presets.find { it.id == id } }
  var name by rememberSaveable { mutableStateOf(old?.label ?: "") }
  var length by rememberSaveable { mutableLongStateOf(old?.total ?: (10 * MINUTE)) }
  fun change(new: List<Preset>) { TimerStore.save(TimerStore.settings.copy(presets = new)); back() }
  Page(if (old == null) "New preset" else "Change preset", back, closes = true, button = { modifier ->
    WideButton("Save", {
      val list = TimerStore.settings.presets
      val new = Preset(old?.id ?: com.beezyworks.timers.shared.newId(), name.trim(), length)
      change(if (list.any { it.id == new.id }) list.map { if (it.id == new.id) new else it } else list + new)
    }, modifier, name.isNotBlank() && length >= 1000)
  }) {
    Keypad(length) { length = it }
    NameField(name) { name = it }
    if (old != null) TextButton({ change(TimerStore.settings.presets.filter { it.id != old.id }) }, Modifier.align(Alignment.CenterHorizontally).heightIn(min = 48.dp)) {
      Text("Delete preset", color = MaterialTheme.colorScheme.error)
    }
  }
}

/** How long a new Pomodoro's rounds are. One that is running keeps its own. */
@Composable
fun PomodoroEditor(back: () -> Unit) {
  val now = TimerStore.settings.pomodoro
  fun save(new: Pomodoro) = TimerStore.save(TimerStore.settings.copy(pomodoro = new))
  Page("Pomodoro", back) {
    Group("Focus, then a break. After ${now.rounds} rounds the break is a long one. Each round waits for you to start it.") {
      Stepper("Focus", Length.short(now.focus), now.focus, 5 * MINUTE, 5 * MINUTE..120 * MINUTE) { save(now.copy(focus = it)) }
      Stepper("Break", Length.short(now.short), now.short, MINUTE, MINUTE..30 * MINUTE) { save(now.copy(short = it)) }
      Stepper("Long break", Length.short(now.long), now.long, 5 * MINUTE, 5 * MINUTE..60 * MINUTE) { save(now.copy(long = it)) }
      Stepper("Rounds", "${now.rounds}", now.rounds.toLong(), 1, 2L..8L) { save(now.copy(rounds = it.toInt())) }
    }
  }
}

@Composable
private fun Stepper(name: String, shown: String, value: Long, step: Long, range: LongRange, change: (Long) -> Unit) =
  Line(name, shown) {
    IconButton({ change((value - step).coerceIn(range)) }, enabled = value > range.first) { Symbol(R.drawable.ic_remove, "Less: $name") }
    IconButton({ change((value + step).coerceIn(range)) }, enabled = value < range.last) { Symbol(R.drawable.ic_add, "More: $name") }
  }
