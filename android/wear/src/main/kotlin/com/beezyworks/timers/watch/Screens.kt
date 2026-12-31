package com.beezyworks.timers.watch

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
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
import androidx.wear.compose.material3.CircularProgressIndicator
import androidx.wear.compose.material3.ColorScheme
import androidx.wear.compose.material3.EdgeButton
import androidx.wear.compose.material3.FilledTonalButton
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.PickerGroup
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.material3.rememberPickerState
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.andList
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
  // Behind the cover, so it lifts to show the new timer. After a failure the chosen time is still there.
  LaunchedEffect(Model.starting?.begun) { if (Model.starting?.begun == true) nav.popBackStack("list", false) }
  SwipeDismissableNavHost(nav, "list") {
    composable("list") {
      val now = rememberNow()
      val ringing = (WristAlarm.ringing(now) + Model.board.items.filter { it.isOver(now) && now - it.end!! < 60 * MINUTE }).firstOrNull()
      val running = Model.board.items.filter { !it.isOver(now) }
      if (ringing != null) Ringing(ringing) else if (running.isEmpty()) StartPad { nav.navigate("dial") } else TimerList(running, now, { nav.navigate("timer/$it") }) { nav.navigate("new") }
    }
    composable("new") { StartPad { nav.navigate("dial") } }
    composable("dial") { CustomTime() }
    composable("timer/{id}") { Manage(it.arguments?.getString("id") ?: "") { nav.popBackStack("list", false) } }
  }
  Model.starting?.let { Starting(it) }
  Problem()
}

/** Covers the screen from the tap until the phone has set the timer, which can take seconds, and then says it has. */
@Composable
private fun Starting(start: Model.Start) {
  BackHandler {}
  Column(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent().changes.forEach { it.consume() } } }.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
    Arrangement.spacedBy(4.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
    if (start.begun) Box(Modifier.size(44.dp).background(Alarm, CircleShape), Alignment.Center) { Icon(painterResource(R.drawable.ic_check), null, Modifier.size(28.dp), Color.Black) }
    else CircularProgressIndicator(Modifier.size(44.dp))
    Text(Length.clock(start.length), style = digits(40.sp), maxLines = 1)
    if (start.title.isNotEmpty()) Text(start.title, Modifier.padding(horizontal = 24.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text(if (start.begun) "Started" else "Starting…", style = MaterialTheme.typography.titleMedium, color = if (start.begun) Alarm else quiet)
  }
}

@Composable
fun Problem() {
  val problem = Model.problem
  AlertDialog(problem != null, { Model.problem = null }, confirmButton = { AlertDialogDefaults.ConfirmButton({ Model.problem = null }) },
    // A title is cut off after three lines.
    title = {}, text = { Text(problem ?: "", style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center) }, dismissButton = {})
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
private fun Gauge(fraction: Float, paused: Boolean, width: Dp, modifier: Modifier) = Canvas(modifier) {
  val w = width.toPx()
  drawCircle(Color.White.copy(alpha = 0.15f), (size.minDimension - w) / 2, style = Stroke(w))
  if (fraction > 0) drawArc(if (paused) quiet else Alarm, -90f + 360 * (1 - fraction), 360 * fraction, false, Offset(w / 2, w / 2), Size(size.width - w, size.height - w), style = Stroke(w, cap = StrokeCap.Round))
}

/** Any length first, then what was started here lately, then one-tap times and the presets. The main screen when nothing is running. */
@Composable
private fun StartPad(custom: () -> Unit) {
  val state = rememberTransformingLazyColumnState()
  ScreenScaffold(state) { padding ->
    TransformingLazyColumn(state = state, contentPadding = padding, verticalArrangement = Arrangement.spacedBy(6.dp)) {
      item { Button(custom, Modifier.fillMaxWidth(), enabled = !Model.busy) { Text("Custom time", Modifier.fillMaxWidth(), textAlign = TextAlign.Center, maxLines = 1) } }
      if (Model.recents.isNotEmpty()) {
        item { Text("Recent", Modifier.fillMaxWidth().padding(start = 14.dp, top = 4.dp), style = MaterialTheme.typography.titleSmall, color = quiet) }
        items(Model.recents, { "recent ${it.id}" }) { Preset(it) }
      }
      items(listOf(listOf(1, 5, 10), listOf(15, 20, 30))) { row ->
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp)) {
          for (n in row) Column(Modifier.weight(1f).aspectRatio(1f).clip(CircleShape).background(MaterialTheme.colorScheme.primaryContainer).clickable(!Model.busy, role = Role.Button) { Model.start("", n * MINUTE) }
            .clearAndSetSemantics { contentDescription = "Start ${Length.spoken(n * MINUTE)}" }, Arrangement.Center, Alignment.CenterHorizontally) {
            Text("$n", fontSize = 23.sp, lineHeight = 24.sp, color = Alarm)
            Text("min", fontSize = 11.sp, lineHeight = 12.sp, fontWeight = FontWeight.Medium, color = Alarm)
          }
        }
      }
      items(Model.board.presets, { it.id }) { Preset(it) }
    }
  }
}

@Composable
private fun Preset(p: WatchBoard.Preset) = FilledTonalButton({ Model.start(p.title, p.length) }, Modifier.fillMaxWidth(), enabled = !Model.busy) {
  Text(p.title.ifEmpty { Length.short(p.length) }, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
  if (p.title.isEmpty()) Icon(painterResource(R.drawable.ic_play_arrow), null, Modifier.size(20.dp), Alarm) else Text(Length.short(p.length), color = Alarm, maxLines = 1)
}

/** Hours, minutes and seconds. The crown or the bezel turns the minutes until another column is tapped. */
@Composable
private fun CustomTime() {
  val hours = rememberPickerState(24, 0)
  val minutes = rememberPickerState(60, 5)
  val seconds = rememberPickerState(60, 0)
  var turning by remember { mutableStateOf(minutes) }
  val length = (hours.selectedOptionIndex * 60 + minutes.selectedOptionIndex) * MINUTE + seconds.selectedOptionIndex * 1000L
  ScreenScaffold(timeText = {}) {
    Column(Modifier.fillMaxSize().padding(top = 18.dp, bottom = 10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
      Row { for ((state, unit) in listOf(hours to "hr", minutes to "min", seconds to "sec"))
        Text(unit, Modifier.width(56.dp), style = MaterialTheme.typography.labelMedium, color = if (turning == state) Alarm else quiet, textAlign = TextAlign.Center) }
      PickerGroup(Modifier.weight(1f).fillMaxWidth(), autoCenter = false) {
        for ((state, unit) in listOf(hours to "hour", minutes to "minute", seconds to "second"))
          PickerGroupItem(state, turning == state, { turning = state }, Modifier.width(56.dp).fillMaxHeight(),
            contentDescription = { "${state.selectedOptionIndex} $unit${if (state.selectedOptionIndex == 1) "" else "s"}" }) { n, on ->
            Text(if (state == hours) "$n" else "%02d".format(n), style = digits(32.sp), maxLines = 1,
              color = if (on && n == state.selectedOptionIndex) Alarm else if (n == state.selectedOptionIndex && n > 0) Color.White else quiet)
          }
      }
      Button({ Model.start("", length) }, Modifier.padding(top = 6.dp), enabled = !Model.busy && length > 0) { Text("Start") }
    }
  }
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
