package com.beezyworks.timers

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE

private val stripTimes = listOf(1, 2, 3, 5, 10, 15, 20, 30, 45, 60)
private val padTimes = listOf(1, 2, 3, 5, 10, 15, 20, 30, 45)

/** One-tap starts under the list: the presets, and round times. With little height they share a row. */
@Composable
fun StartStrip(low: Boolean, edit: () -> Unit) = Surface(color = MaterialTheme.colorScheme.surfaceContainer) {
  Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(vertical = 12.dp), Arrangement.spacedBy(12.dp)) {
    if (low) Scrolls(8.dp) { Chips(edit); Times(52.dp) } else {
      Scrolls(8.dp) { Chips(edit) }
      Scrolls(10.dp) { Times(64.dp) }
    }
  }
}

@Composable
private fun Scrolls(gap: Dp, content: @Composable RowScope.() -> Unit) =
  Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(gap), Alignment.CenterVertically, content)

@Composable
private fun Chips(edit: () -> Unit) {
  @Composable fun chip(name: String, length: String, start: () -> Unit, menu: @Composable (() -> Unit) -> Unit) =
    Starts(CircleShape, start, "$name, $length. Starts it", menu) {
      Row(Modifier.background(MaterialTheme.colorScheme.surfaceContainerHighest).heightIn(min = 48.dp).padding(horizontal = 18.dp), Arrangement.spacedBy(7.dp), Alignment.CenterVertically) {
        Text(name, Modifier.widthIn(max = 180.dp), style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(length, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
      }
    }
  for (p in TimerStore.settings.presets) chip(p.label, Length.short(p.total), { TimerStore.start(p) }) { close ->
    StartMenu(p.label, p.total, close)
    Item("Edit presets", R.drawable.ic_edit) { close(); edit() }
  }
  chip("Pomodoro", TimerStore.settings.pomodoro.lengths, { TimerStore.startPomodoro() }) { close ->
    PomodoroMenu(close)
    Item("Change lengths", R.drawable.ic_edit) { close(); edit() }
  }
}

@Composable
private fun Times(size: Dp) { for (n in stripTimes) TimeButton(n, size, Modifier.size(size)) }

/** The same with room to spread out: the main screen when nothing is running, and always there on a tablet. */
@Composable
fun StartPad(modifier: Modifier = Modifier, edit: () -> Unit) = Column(modifier.widthIn(max = 340.dp), Arrangement.spacedBy(24.dp)) {
  Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
    for (row in padTimes.chunked(3)) Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
      for (n in row) TimeButton(n, 92.dp, Modifier.weight(1f).aspectRatio(1f))
    }
  }
  Column {
    @Composable fun row(name: String, length: String, start: () -> Unit, menu: @Composable (() -> Unit) -> Unit) {
      Starts(RoundedCornerShape(12.dp), start, "$name, $length. Starts it", menu) {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
          Text(name, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
          Text(length, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
        }
      }
      HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
    }
    for (p in TimerStore.settings.presets) row(p.label, Length.short(p.total), { TimerStore.start(p) }) { StartMenu(p.label, p.total, it) }
    row("Pomodoro", TimerStore.settings.pomodoro.lengths, { TimerStore.startPomodoro() }) { PomodoroMenu(it) }
    TextButton(edit, Modifier.heightIn(min = 48.dp)) { Text("Edit presets", color = MaterialTheme.colorScheme.onSurfaceVariant) }
  }
}

@Composable
private fun TimeButton(minutes: Int, size: Dp, modifier: Modifier) {
  val length = minutes * MINUTE
  Starts(CircleShape, { TimerStore.start(length = length) }, "Start ${Length.spoken(length)}", { StartMenu("", length, it) }, modifier) {
    Column(modifier.background(MaterialTheme.colorScheme.secondaryContainer), Arrangement.Center, Alignment.CenterHorizontally) {
      // It fills a circle, so it can't grow with the phone's text size.
      fun text(share: Float) = size * share
      with(LocalDensity.current) {
        Text(if (minutes == 60) "1" else "$minutes", style = digits(text(0.38f).toSp()).copy(fontWeight = FontWeight.Normal), color = MaterialTheme.colorScheme.onSecondaryContainer)
        Text(if (minutes == 60) "hr" else "min", fontSize = text(0.19f).toSp(), lineHeight = text(0.2f).toSp(), fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSecondaryContainer)
      }
    }
  }
}

/** Starts a timer on a tap. A long press offers other ways to start it, if there is anyone to share with. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Starts(shape: Shape, start: () -> Unit, says: String, menu: @Composable (() -> Unit) -> Unit, modifier: Modifier = Modifier, content: @Composable () -> Unit) {
  var open by remember { mutableStateOf(false) }
  val haptic = LocalHapticFeedback.current
  Box(modifier) {
    Box(Modifier.clip(shape).combinedClickable(role = Role.Button, onLongClickLabel = "More ways to start it",
      onLongClick = { haptic.performHapticFeedback(HapticFeedbackType.LongPress); open = true },
      onClick = { haptic.performHapticFeedback(HapticFeedbackType.Confirm); start() }).semantics { contentDescription = says }) {
      Box(Modifier.clearAndSetSemantics {}) { content() }
    }
    DropdownMenu(open, { open = false }) { menu { open = false } }
  }
}

@Composable
private fun Item(text: String, icon: Int, onClick: () -> Unit) = DropdownMenuItem({ Text(text) }, onClick, leadingIcon = { Symbol(icon) })

/** For someone else too, or the other way from the default. */
@Composable
private fun StartMenu(label: String, length: Long, close: () -> Unit) {
  val store = TimerStore
  Item("Start", R.drawable.ic_play_arrow) { close(); store.start(label, length) }
  for (p in store.others) Item("Start and push to ${p.name}", R.drawable.ic_arrow_outward) { close(); store.start(label, length, people = listOf(p.id)) }
  if (store.others.isEmpty()) return
  val shared = !store.settings.sharedByDefault
  Item(if (shared) "Start and show the household" else "Start private", if (shared) R.drawable.ic_visibility else R.drawable.ic_visibility_off) { close(); store.start(label, length, shared) }
}

/** A Pomodoro starts private, so this is how to share one. */
@Composable
private fun PomodoroMenu(close: () -> Unit) {
  val store = TimerStore
  Item("Start", R.drawable.ic_play_arrow) { close(); store.startPomodoro() }
  for (p in store.others) Item("Start and push to ${p.name}", R.drawable.ic_arrow_outward) { close(); store.startPomodoro(people = listOf(p.id)) }
  if (store.others.isNotEmpty()) Item("Start and show the household", R.drawable.ic_visibility) { close(); store.startPomodoro(shared = true) }
}
