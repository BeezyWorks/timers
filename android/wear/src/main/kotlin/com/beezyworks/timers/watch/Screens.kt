package com.beezyworks.timers.watch

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.wear.compose.foundation.lazy.TransformingLazyColumn
import androidx.wear.compose.foundation.lazy.items
import androidx.wear.compose.foundation.lazy.rememberTransformingLazyColumnState
import androidx.wear.compose.material3.AlertDialog
import androidx.wear.compose.material3.AlertDialogDefaults
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.ColorScheme
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.FilledTonalButton
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.andList
import com.beezyworks.timers.shared.newId
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

val Alarm = Color(0xFFFF9F0A)
private val quiet = Color(0xFFB5AEA8)
private val colors = ColorScheme(
  primary = Alarm, onPrimary = Color.Black, primaryDim = Color(0xFFE08A00), primaryContainer = Color(0xFF3D2703), onPrimaryContainer = Alarm,
  secondary = Alarm, onSecondary = Color.Black, secondaryContainer = Color(0xFF3D2703), onSecondaryContainer = Alarm, onSurfaceVariant = quiet,
  surfaceContainerLow = Color(0xFF1C1A19), surfaceContainer = Color(0xFF262322), surfaceContainerHigh = Color(0xFF322E2C))

@Composable
fun Theme(content: @Composable () -> Unit) = MaterialTheme(colors) { AppScaffold { content() } }

private fun digits(size: TextUnit) = TextStyle(fontSize = size, lineHeight = size * 1.1f, fontWeight = FontWeight.Light, fontFeatureSettings = "tnum")

/** The time, every second, on the seconds of whichever timer matters. */
@Composable
private fun rememberNow(end: Long? = null): Long {
  var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
  LaunchedEffect(end) {
    while (true) {
      now = System.currentTimeMillis()
      delay(if (end == null) 250 else Math.floorMod(end - now, 1000L).let { if (it < 5) it + 1000 else it })
    }
  }
  return now
}

@Composable
fun App(start: String) {
  val nav = rememberSwipeDismissableNavController()
  LaunchedEffect(Unit) { if (start != "list") nav.navigate(start) }
  val home = { nav.popBackStack("list", false); Unit }
  SwipeDismissableNavHost(nav, "list") {
    composable("list") {
      val now = rememberNow()
      val ringing = (WristAlarm.ringing(now) + Model.board.items.filter { it.isOver(now) && now - it.end!! < 60 * MINUTE }).firstOrNull()
      val running = Model.board.items.filter { !it.isOver(now) }
      if (ringing != null) Ringing(ringing) else if (running.isEmpty()) StartPad({ nav.navigate("dial") }) {} else TimerList(running, now, { nav.navigate("timer/$it") }) { nav.navigate("new") }
    }
    composable("new") { StartPad({ nav.navigate("dial") }, home) }
    composable("dial") { Dial { length -> start("", length, home) } }
    composable("timer/{id}") { Manage(it.arguments?.getString("id") ?: "") { nav.popBackStack("list", false) } }
  }
  Problem()
}

@Composable
fun Problem() {
  val problem = Model.problem
  AlertDialog(problem != null, { Model.problem = null }, confirmButton = { AlertDialogDefaults.ConfirmButton({ Model.problem = null }) },
    title = { Text(problem ?: "", style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center) }, dismissButton = {})
}

@Composable
private fun TimerList(items: List<WatchBoard.Item>, now: Long, open: (String) -> Unit, add: () -> Unit) {
  val state = rememberTransformingLazyColumnState()
  ScreenScaffold(state, edgeButton = { EdgeButton(add) { Icon(painterResource(R.drawable.ic_add), "New timer") } }) { padding ->
    TransformingLazyColumn(state = state, contentPadding = padding, verticalArrangement = Arrangement.spacedBy(6.dp)) {
      items(items, { it.id }) { item ->
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(MaterialTheme.colorScheme.surfaceContainer).clickable(role = Role.Button) { open(item.id) }.padding(start = 16.dp, end = 8.dp, top = 6.dp, bottom = 8.dp),
          Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
          Column(Modifier.weight(1f).clearAndSetSemantics { contentDescription = "${item.title}, ${Length.spoken(item.remaining(now))} left${if (item.end == null) ", paused" else ""}" }) {
            val time = Length.clock(item.remaining(now))
            Text(time, style = digits(if (time.length > 5) 26.sp else 32.sp), maxLines = 1, color = if (item.end == null) quiet else Color.White)
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
              Text(item.title, Modifier.weight(1f, false), style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
              item.others.take(3).forEach { Initial(it) }
            }
          }
          Box(Modifier.size(50.dp).clip(CircleShape).clickable(!Model.busy, role = Role.Button) { Model.ask(WatchAsk(if (item.end == null) What.RESUME else What.PAUSE, item.id)) }
            .semantics { contentDescription = (if (item.end == null) "Resume " else "Pause ") + item.title }, Alignment.Center) {
            Gauge(item.fraction(now), item.end == null, 4.dp, Modifier.fillMaxSize().padding(3.dp))
            Icon(painterResource(if (item.end == null) R.drawable.ic_play_arrow else R.drawable.ic_pause), null, Modifier.size(22.dp), Alarm)
          }
        }
      }
    }
  }
}

@Composable
private fun Initial(name: String) = Box(Modifier.size(17.dp).background(Alarm, CircleShape), Alignment.Center) { Text(name.take(1), fontSize = 10.sp, lineHeight = 10.sp, fontWeight = FontWeight.Bold, color = Color.Black) }

/** Empties clockwise from the top. */
@Composable
private fun Gauge(fraction: Float, paused: Boolean, width: Dp, modifier: Modifier, fills: Boolean = false) = Canvas(modifier) {
  val w = width.toPx()
  drawCircle(if (fills) Alarm.copy(alpha = 0.2f) else Color.White.copy(alpha = 0.15f), (size.minDimension - w) / 2, style = Stroke(w))
  if (fraction > 0) drawArc(if (paused) quiet else Alarm, if (fills) -90f else -90f + 360 * (1 - fraction), 360 * fraction, false, Offset(w / 2, w / 2), Size(size.width - w, size.height - w), style = Stroke(w, cap = StrokeCap.Round))
}

/** One-tap starts, like the phone's pad but fewer times, so the presets show too. The main screen when nothing is running. */
@Composable
private fun StartPad(dial: () -> Unit, started: () -> Unit) {
  val state = rememberTransformingLazyColumnState()
  ScreenScaffold(state) { padding ->
    TransformingLazyColumn(state = state, contentPadding = padding, verticalArrangement = Arrangement.spacedBy(6.dp)) {
      items(listOf(listOf(1, 5, 10), listOf(15, 20, 30))) { row ->
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp)) {
          for (n in row) Column(Modifier.weight(1f).aspectRatio(1f).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer).clickable(!Model.busy, role = Role.Button) { start("", n * MINUTE, started) }
            .clearAndSetSemantics { contentDescription = "Start ${Length.spoken(n * MINUTE)}" }, Arrangement.Center, Alignment.CenterHorizontally) {
            Text("$n", fontSize = 23.sp, lineHeight = 24.sp, color = Alarm)
            Text("min", fontSize = 11.sp, lineHeight = 12.sp, fontWeight = FontWeight.Medium, color = Alarm)
          }
        }
      }
      items(Model.board.presets, { it.id }) { p ->
        FilledTonalButton({ start(p.title, p.length, started) }, Modifier.fillMaxWidth(), enabled = !Model.busy) {
          Text(p.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
          Text(Length.short(p.length), color = Alarm, maxLines = 1)
        }
      }
      item { FilledTonalButton(dial, Modifier.fillMaxWidth(), enabled = !Model.busy) { Text("Other…") } }
    }
  }
}

private fun start(title: String, length: Long, started: () -> Unit) {
  // The watch picks the id, so it knows which timer is its own.
  val id = newId()
  WristAlarm.own(id)
  Model.ask(WatchAsk(What.START, id, title, length), started)
}

/** Turn the crown or the bezel for the minutes, or tap. Once round is an hour. */
@Composable
private fun Dial(start: (Long) -> Unit) {
  var minutes by remember { mutableFloatStateOf(25f) }
  val whole = minutes.toInt().coerceIn(1, 300)
  val haptic = LocalHapticFeedback.current
  val focus = remember { FocusRequester() }
  fun turn(by: Float) {
    val before = minutes.toInt()
    minutes = (minutes + by).coerceIn(1f, 300.9f)
    if (minutes.toInt() != before) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
  }
  LaunchedEffect(Unit) { focus.requestFocus() }
  ScreenScaffold(timeText = {}) {
    Box(Modifier.fillMaxSize().onRotaryScrollEvent { turn(it.verticalScrollPixels / 40); true }.focusRequester(focus).focusable(), Alignment.Center) {
      Gauge(if (whole % 60 == 0) 1f else whole % 60 / 60f, false, 9.dp, Modifier.fillMaxSize().padding(4.dp), fills = true)
      Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
          Nudge(R.drawable.ic_remove, "One minute less") { turn(-1f) }
          Column(Modifier.size(82.dp, 66.dp).semantics(mergeDescendants = true) { contentDescription = Length.spoken(whole * MINUTE) }, Arrangement.Center, Alignment.CenterHorizontally) {
            Text(if (whole < 60) "$whole" else "%d:%02d".format(whole / 60, whole % 60), style = digits(38.sp), maxLines = 1)
            Text(if (whole < 60) "min" else "hr", style = MaterialTheme.typography.bodySmall, color = quiet)
          }
          Nudge(R.drawable.ic_add, "One minute more") { turn(1f) }
        }
        Button({ start(whole * MINUTE) }, enabled = !Model.busy) { Text("Start") }
      }
    }
  }
}

@Composable
private fun Nudge(icon: Int, says: String, act: () -> Unit) = Box(Modifier.size(44.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainer).clickable(role = Role.Button, onClick = act), Alignment.Center) {
  Icon(painterResource(icon), says, Modifier.size(22.dp))
}

/** One timer: more or less time, or end it. */
@Composable
private fun Manage(id: String, close: () -> Unit) {
  val item = Model.board.items.find { it.id == id }
  LaunchedEffect(item == null) { if (item == null) close() }
  if (item == null) return
  var asking by remember { mutableStateOf(false) }
  val now = rememberNow(item.end)
  LaunchedEffect(item.isOver(now)) { if (item.isOver()) close() }
  val end = { Model.ask(WatchAsk(What.CANCEL, id), close) }
  val state = rememberTransformingLazyColumnState()
  ScreenScaffold(state) { padding ->
    TransformingLazyColumn(state = state, contentPadding = padding, verticalArrangement = Arrangement.spacedBy(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
      item {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
          Text(item.title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
          Text(Length.clock(item.remaining(now)), style = digits(42.sp), maxLines = 1)
          if (item.others.isNotEmpty()) Text("Also rings for ${item.others.andList()}", style = MaterialTheme.typography.bodySmall, color = quiet, textAlign = TextAlign.Center)
        }
      }
      item {
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp)) {
          Wide("−1 min", Modifier.weight(1f), !Model.busy && item.remaining(now) >= 61_000) { Model.ask(WatchAsk(What.ADD, id, ms = -MINUTE)) }
          Wide("+1 min", Modifier.weight(1f), !Model.busy) { Model.ask(WatchAsk(What.ADD, id, ms = MINUTE)) }
        }
      }
      if (item.next != null) item { Wide("Skip to the next round", Modifier.fillMaxWidth(), !Model.busy) { Model.ask(WatchAsk(What.NEXT, id)) } }
      item {
        Button({ if (item.others.isEmpty()) end() else asking = true }, Modifier.fillMaxWidth(), enabled = !Model.busy,
          colors = ButtonDefaults.filledTonalButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
          Text(if (item.next != null) "End Pomodoro" else if (item.others.isEmpty()) "Cancel timer" else "Cancel for everyone", Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
        }
      }
    }
  }
  AlertDialog(asking, { asking = false }, confirmButton = { AlertDialogDefaults.ConfirmButton({ asking = false; end() }) },
    title = { Text("End it for ${item.others.andList()} too?", textAlign = TextAlign.Center) }, dismissButton = { AlertDialogDefaults.DismissButton({ asking = false }) })
}

@Composable
private fun Wide(text: String, modifier: Modifier, enabled: Boolean, act: () -> Unit) =
  FilledTonalButton(act, modifier, enabled = enabled) { Text(text, Modifier.fillMaxWidth(), textAlign = TextAlign.Center, maxLines = 1) }

/** Time's up. */
@Composable
fun Ringing(item: WatchBoard.Item) {
  val state = rememberTransformingLazyColumnState()
  val alone = item.others.isEmpty()
  val stop = { scope.launch { Model.stop(item) }; Unit }
  ScreenScaffold(state, Modifier.background(Alarm), timeText = {}) { padding ->
    TransformingLazyColumn(Modifier.fillMaxSize().background(Alarm), state, padding, verticalArrangement = Arrangement.spacedBy(7.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally) {
      item {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
          Text(item.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold, color = Color.Black, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
          Text(if (alone) "Time’s up" else "Also ringing for ${item.others.andList()}", style = MaterialTheme.typography.bodySmall, color = Color.Black, textAlign = TextAlign.Center)
        }
      }
      if (item.next != null) item { Big(item.next!!, Color.Black, Alarm) { Model.ask(WatchAsk(What.NEXT, item.id)) } }
      item { if (item.next == null) Big(if (alone) "Stop" else "Stop mine", Color.Black, Alarm, stop) else Big("Stop", Color.Black.copy(alpha = 0.15f), Color.Black, stop) }
      if (!alone && !item.guest && item.next == null) item { Big("Stop all", Color.Black.copy(alpha = 0.15f), Color.Black) { Model.ask(WatchAsk(What.CANCEL, item.id)) } }
      if (!item.guest) item {
        Box(Modifier.heightIn(min = 44.dp).clip(CircleShape).clickable(!Model.busy, role = Role.Button) { Model.ask(WatchAsk(What.ADD, item.id, ms = MINUTE)) }.padding(horizontal = 24.dp), Alignment.Center) {
          Text("+1 min", fontWeight = FontWeight.SemiBold, color = Color.Black)
        }
      }
    }
  }
}

@Composable
private fun Big(text: String, fill: Color, color: Color, act: () -> Unit) =
  Box(Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(CircleShape).background(fill).clickable(!Model.busy, role = Role.Button, onClick = act), Alignment.Center) {
    Text(text, style = MaterialTheme.typography.titleMedium, color = color, textAlign = TextAlign.Center)
  }
