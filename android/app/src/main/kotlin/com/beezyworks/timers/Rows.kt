package com.beezyworks.timers

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Pomodoro
import kotlinx.coroutines.launch

private val card = RoundedCornerShape(28.dp)

/** Side by side, or under each other when the text is big. */
@Composable
fun Flow(modifier: Modifier = Modifier, gap: Dp = 12.dp, align: Alignment.Vertical = Alignment.CenterVertically, content: @Composable FlowScope.() -> Unit) {
  if (bigText) Column(modifier, Arrangement.spacedBy(gap)) { FlowScope { this@FlowScope.fillMaxWidth() }.content() }
  else Row(modifier, Arrangement.spacedBy(gap), align) { FlowScope { this@FlowScope.weight(it) }.content() }
}
class FlowScope(private val grows: Modifier.(Float) -> Modifier) {
  /** Takes the room there is. */
  fun Modifier.grow(share: Float = 1f) = grows(share)
}

/** A running or paused timer, and who else it rings for. Swipe to cancel or add five minutes; hold for everything else. */
@Composable
fun TimerCard(timer: HouseTimer, modifier: Modifier = Modifier, open: () -> Unit) {
  var asking by remember { mutableStateOf(false) }
  val cancel = { asking = !TimerStore.cancelIfAlone(timer) }
  val swipe = rememberSwipeToDismissBoxState()
  val scope = rememberCoroutineScope()
  val mine = timer.linkFrom == null
  SwipeToDismissBox(
    swipe, modifier = modifier, enableDismissFromStartToEnd = mine,
    onDismiss = {
      if (it == SwipeToDismissBoxValue.EndToStart) cancel() else TimerStore.add(5 * MINUTE, timer.id)
      scope.launch { swipe.reset() }
    },
    backgroundContent = {
      val ending = swipe.dismissDirection == SwipeToDismissBoxValue.EndToStart
      val scheme = MaterialTheme.colorScheme
      Box(Modifier.fillMaxSize().background(if (ending) scheme.errorContainer else scheme.secondaryContainer, card).padding(horizontal = 24.dp),
        if (ending) Alignment.CenterEnd else Alignment.CenterStart) {
        Text(if (!ending) "+5 min" else if (mine) "Cancel" else "Remove", style = MaterialTheme.typography.titleMedium,
          color = if (ending) scheme.onErrorContainer else scheme.onSecondaryContainer)
      }
    },
  ) {
    WithMenu(timer, open, cancel, card, MaterialTheme.colorScheme.surfaceContainer) {
      Flow(Modifier.padding(start = 22.dp, top = 14.dp, end = 16.dp, bottom = 16.dp)) {
        Column(Modifier.grow().clearAndSetSemantics { contentDescription = timer.spoken() }) {
          Caption(timer)
          Text(Length.clock(timer.remaining(nowFor(timer))), style = digits(52.sp), maxLines = 1,
            color = if (timer.isPaused) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
          if (mine) {
            MinuteOrSkip(timer, 52.dp)
            PauseRing(timer, 64.dp)
          } else Ring(timer, nowFor(timer), 4.5.dp, Modifier.size(64.dp))
        }
      }
    }
  }
  if (asking) ConfirmCancel(timer) { asking = false }
}

/** A surface that opens on a tap and shows its menu on a long press. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun WithMenu(timer: HouseTimer, open: () -> Unit, cancel: () -> Unit, shape: androidx.compose.ui.graphics.Shape, color: Color, content: @Composable () -> Unit) {
  var menu by remember { mutableStateOf(false) }
  val haptic = LocalHapticFeedback.current
  Box {
    Surface(Modifier.clip(shape).combinedClickable(role = Role.Button, onClickLabel = "Open", onLongClickLabel = "More",
      onLongClick = { haptic.performHapticFeedback(HapticFeedbackType.LongPress); menu = true }, onClick = open), shape, color, content = content)
    DropdownMenu(menu, { menu = false }) { TimerMenu(timer, open, cancel) { menu = false } }
  }
}

@Composable
private fun TimerMenu(timer: HouseTimer, open: () -> Unit, cancel: () -> Unit, close: () -> Unit) {
  val store = TimerStore
  @Composable fun item(text: String, icon: Int, act: () -> Unit) = DropdownMenuItem({ Text(text) }, { close(); act() }, leadingIcon = { Symbol(icon) })
  if (timer.linkFrom != null) return item("Remove from this $kind", R.drawable.ic_close, cancel)
  item(if (timer.isReady) "Start" else if (timer.isPaused) "Resume" else "Pause", if (timer.isPaused) R.drawable.ic_play_arrow else R.drawable.ic_pause) { store.pauseOrResume(timer) }
  if (timer.pomodoro != null) item("Skip to the next round", R.drawable.ic_skip_next) { store.next(timer.id) }
  item("Add 1 minute", R.drawable.ic_add) { store.add(MINUTE, timer.id) }
  item("Add 5 minutes", R.drawable.ic_add) { store.add(5 * MINUTE, timer.id) }
  val free = store.others.filter { o -> !timer.isAsking(o.id) && timer.people.none { it.id == o.id && !it.dismissed } }
  if (free.isNotEmpty()) HorizontalDivider()
  for (p in free) item("Push to ${p.name}", R.drawable.ic_arrow_outward) { store.push(timer.id, p.id) }
  HorizontalDivider()
  item(if (timer.pomodoro != null) "Open" else if (store.others.isEmpty()) "Name and more" else "Name, people and more", R.drawable.ic_tune, open)
  item(if (timer.pomodoro == null) "Cancel timer" else "End Pomodoro", R.drawable.ic_close, cancel)
}

/** One more minute or, for a Pomodoro, on to the next round. */
@Composable
fun MinuteOrSkip(timer: HouseTimer, size: Dp) {
  if (timer.pomodoro == null) RoundButton("+1", "Add a minute to ${timer.title}", size) { TimerStore.add(MINUTE, timer.id) }
  else RoundButton(null, "Skip ${timer.title}", size, icon = R.drawable.ic_skip_next) { TimerStore.next(timer.id) }
}

@Composable
fun RoundButton(text: String?, says: String, size: Dp, icon: Int? = null, enabled: Boolean = true, fill: Color = MaterialTheme.colorScheme.surfaceContainerHighest,
  color: Color = MaterialTheme.colorScheme.onSurface, onClick: () -> Unit) {
  val haptic = LocalHapticFeedback.current
  Surface({ haptic.performHapticFeedback(HapticFeedbackType.ContextClick); onClick() }, Modifier.size(size).semantics { role = Role.Button; contentDescription = says }, enabled, CircleShape,
    if (enabled) fill else fill.copy(alpha = 0.4f), if (enabled) color else color.copy(alpha = 0.38f)) {
    Box(contentAlignment = Alignment.Center) {
      if (icon != null) Symbol(icon, modifier = Modifier.size(size * 0.44f))
      if (text != null) Text(text, Modifier.clearAndSetSemantics {}, fontWeight = FontWeight.Medium, fontSize = 17.sp, maxLines = 1)
    }
  }
}

/** The pause button, with the time left as its rim. */
@Composable
fun PauseRing(timer: HouseTimer, size: Dp) {
  val haptic = LocalHapticFeedback.current
  val says = (if (timer.isReady) "Start " else if (timer.isPaused) "Resume " else "Pause ") + timer.title
  Box(Modifier.size(size).clip(CircleShape).clickable(role = Role.Button) {
    haptic.performHapticFeedback(if (timer.isPaused) HapticFeedbackType.ToggleOn else HapticFeedbackType.ToggleOff)
    TimerStore.pauseOrResume(timer)
  }.semantics { contentDescription = says }, Alignment.Center) {
    Ring(timer, nowFor(timer), size / 14, Modifier.fillMaxSize())
    Symbol(if (timer.isPaused) R.drawable.ic_play_arrow else R.drawable.ic_pause, modifier = Modifier.size(size * 0.46f), tint = MaterialTheme.colorScheme.tertiary)
  }
}

/** The name, and whatever else is worth knowing at a glance. */
@Composable
private fun Caption(timer: HouseTimer) {
  val quiet = MaterialTheme.colorScheme.onSurfaceVariant
  Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
    Text(timer.title, Modifier.weight(1f, false), style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Company(timer)
    if (timer.isPaused) Text(if (timer.isReady) "ready" else "paused", color = quiet, maxLines = 1)
    (timer.linkFrom ?: timer.source)?.let { Text("from $it", Modifier.weight(1f, false), color = quiet, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    if (timer.shared) Symbol(R.drawable.ic_visibility, modifier = Modifier.size(18.dp), tint = quiet)
  }
}

/** Time's up: the only big orange thing in the app. */
@Composable
fun RingingCard(timer: HouseTimer, modifier: Modifier = Modifier, open: () -> Unit) {
  val company = TimerStore.company(timer)
  Surface(open, modifier.fillMaxWidth(), shape = card, color = Alarm, contentColor = Color.Black) {
    Column(Modifier.padding(20.dp), Arrangement.spacedBy(18.dp)) {
      Flow(Modifier.clearAndSetSemantics { contentDescription = timer.spoken() }, align = Alignment.Top) {
        Column(Modifier.grow()) {
          Text(timer.title, style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
          Text(if (company.isEmpty()) "Time’s up" else "Also ringing for ${TimerStore.names(company)}", style = MaterialTheme.typography.bodyLarge)
        }
        Text(Length.since(timer.endsAt, nowFor(timer)), style = digits(42.sp), maxLines = 1)
      }
      StopButtons(timer.id, timer.pomodoro, timer.linkFrom != null, company.isEmpty(), TimerStore.names(company), onOrange = true)
    }
  }
}

/** Alone there is one Stop. With others still ringing there are two, in the words the alarm itself uses. */
@Composable
fun StopButtons(id: String, round: Pomodoro?, guest: Boolean, alone: Boolean, others: String = "", onOrange: Boolean = false) {
  val act = { act: Act -> scope.launch { act.run(id, round?.step ?: -1) }; Unit }
  val scheme = MaterialTheme.colorScheme
  // On orange the colours turn over.
  @Composable fun main(text: String, says: String, modifier: Modifier, onClick: () -> Unit) = WideButton(text, onClick, modifier.semantics { contentDescription = says },
    fill = if (onOrange) Color.Black else Alarm, color = if (onOrange) Alarm else Color.Black)
  @Composable fun second(text: String, says: String, modifier: Modifier, strong: Boolean = false, onClick: () -> Unit) = WideButton(text, onClick, modifier.semantics { contentDescription = says },
    fill = if (strong) (if (onOrange) Color.White else scheme.onSurface) else if (onOrange) Color.Black.copy(alpha = 0.13f) else scheme.surfaceContainerHighest,
    color = if (strong) (if (onOrange) Color.Black else scheme.surface) else if (onOrange) Color.Black else scheme.onSurface)
  Column {
    Flow(gap = 10.dp) {
      if (round != null) {
        main(round.startNext, round.startNext, Modifier.grow(1.5f)) { act(Act.NEXT) }
        // This leaves the next round ready, so it can wait.
        second("Stop", if (round.isLast) "Stop, and end the Pomodoro" else "Stop. The next round waits until you start it", Modifier.grow()) { act(Act.DISMISS) }
      } else {
        main(if (alone) "Stop" else "Stop mine", if (alone) "Stop" else "Stop mine. It keeps ringing for ${others.ifEmpty { "the others" }}", Modifier.grow(if (alone) 1.5f else 1f)) { act(Act.DISMISS) }
        if (!guest && alone) second("+1 min", "Add a minute", Modifier.grow()) { act(Act.ADD) }
        if (!guest && !alone) second("Stop all", "Stop all", Modifier.grow(), strong = true) { act(Act.CANCEL) }
      }
    }
    if (!guest && (round != null || !alone)) TextButton({ act(Act.ADD) }, Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { contentDescription = "Add a minute" }) {
      Text("+1 min", color = if (onOrange) Color.Black else scheme.onSurface)
    }
  }
}

/** A timer someone wants to share. It rings here only after a yes. */
@Composable
fun OfferCard(timer: HouseTimer, modifier: Modifier = Modifier) {
  val line = "${TimerStore.name(timer.offeredBy ?: "")} would like to share this timer with you"
  Surface(modifier.fillMaxWidth(), card, MaterialTheme.colorScheme.surfaceContainerHigh) {
    Column(Modifier.padding(20.dp), Arrangement.spacedBy(18.dp)) {
      Flow(Modifier.clearAndSetSemantics { contentDescription = "${timer.title}, ${Length.spoken(timer.remaining())} left. $line" }, align = Alignment.Top) {
        Column(Modifier.grow()) {
          Text(timer.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, maxLines = 2)
          Text(line, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(Length.clock(timer.remaining(nowFor(timer))), style = digits(36.sp), maxLines = 1)
      }
      Flow(gap = 10.dp) {
        WideButton("Accept", { TimerStore.answer(timer.id, true) }, Modifier.grow())
        QuietButton("No thanks", { TimerStore.answer(timer.id, false) }, Modifier.grow())
      }
    }
  }
}

/** Someone else's shared timer, or mine that I turned off for me. Silent here until asked. */
@Composable
fun HouseholdCard(timer: HouseTimer, modifier: Modifier = Modifier, open: () -> Unit) {
  var asking by remember { mutableStateOf(false) }
  val store = TimerStore
  val line = "${timer.title}, ${if (store.isMine(timer)) "yours" else "${store.name(timer.owner)}’s"}" + if (timer.isPaused) ", paused" else ""
  Box(modifier) {
    WithMenu(timer, open, { asking = !store.cancelIfAlone(timer) }, card, MaterialTheme.colorScheme.surfaceContainerLow) {
      Flow(Modifier.padding(start = 22.dp, top = 12.dp, end = 16.dp, bottom = 14.dp)) {
        Column(Modifier.grow().clearAndSetSemantics { contentDescription = "$line, ${Length.spoken(timer.remaining())} left" }) {
          Text(line, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 2, overflow = TextOverflow.Ellipsis)
          Text(Length.clock(timer.remaining(nowFor(timer))), style = digits(34.sp), color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
        }
        FilledTonalButton({ store.setRings(timer.id, true) }, Modifier.heightIn(min = 48.dp)) {
          Symbol(R.drawable.ic_notifications, modifier = Modifier.padding(end = 8.dp).size(18.dp))
          Text("Ring for me")
        }
      }
    }
  }
  if (asking) ConfirmCancel(timer) { asking = false }
}

/** It would end for other people too. */
@Composable
fun ConfirmCancel(timer: HouseTimer, close: () -> Unit) {
  val store = TimerStore
  val company = store.company(timer)
  val link = when (timer.guests) { 0 -> ""; 1 -> "1 phone has it by your link."; else -> "${timer.guests} phones have it by your link." }
  AlertDialog(close,
    confirmButton = {
      TextButton({ close(); store.cancel(timer.id) }) {
        Text(if (timer.pomodoro != null) "End Pomodoro" else if (company.isEmpty()) "Cancel timer" else "Cancel for everyone", color = MaterialTheme.colorScheme.error)
      }
    },
    dismissButton = {
      if (timer.rings && company.isNotEmpty()) TextButton({ close(); store.setRings(timer.id, false) }) { Text("Only turn off mine") }
      TextButton(close) { Text("Keep it") }
    },
    title = { Text(if (timer.pomodoro == null) "Cancel ${timer.title}?" else "End the Pomodoro?") },
    text = { Text(if (company.isNotEmpty()) "It’s also set for ${store.names(company)}. $link".trim() else if (timer.guests > 0) link else "${store.name(timer.owner)} started it.") })
}
