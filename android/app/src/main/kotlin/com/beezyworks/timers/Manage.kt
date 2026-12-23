package com.beezyworks.timers

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import java.util.Date

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sheet(close: () -> Unit, content: @Composable ColumnScope.() -> Unit) =
  ModalBottomSheet(close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = MaterialTheme.colorScheme.surface, content = content)

/** One timer: change it, see who it rings for, push it. `showsRing` is off where the timer is already big on screen. */
@Composable
fun Manage(id: String, showsRing: Boolean = true, close: () -> Unit) {
  val timer = TimerStore.timer(id) ?: return
  var sharing by remember(id) { mutableStateOf(false) }
  Column(Modifier.verticalScroll(rememberScrollState()).then(if (showsRing) Modifier else Modifier.statusBarsPadding()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 20.dp),
    Arrangement.spacedBy(20.dp)) {
    if (showsRing) {
      Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(24.dp), Alignment.CenterHorizontally) {
        BigRing(timer, Modifier.widthIn(max = 280.dp))
        if (timer.isOver(nowFor(timer))) StopButtons(timer.id, timer.pomodoro, timer.linkFrom != null, TimerStore.company(timer).isEmpty(), TimerStore.names(TimerStore.company(timer)))
        else if (timer.linkFrom == null) Controls(timer)
      }
    } else {
      Row(Modifier.fillMaxWidth().padding(top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(timer.title, Modifier.weight(1f), style = MaterialTheme.typography.headlineSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        CloseButton(close)
      }
      if (!timer.isOver(nowFor(timer)) && timer.linkFrom == null) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(14.dp, Alignment.CenterHorizontally)) { Nudges(timer) }
    }
    val from = timer.linkFrom
    if (from != null) Group("Only $from can change it. If they pause it, add time or cancel, it changes here too.") {
      Line("Shared by", from)
      Tap("Remove from this $kind", color = MaterialTheme.colorScheme.error) { TimerStore.cancel(timer.id) }
    } else Own(timer, showsRing) { sharing = true }
  }
  if (sharing) Sheet({ sharing = false }) { ShareTimer(timer.id) }
}

@Composable
private fun Own(timer: HouseTimer, showsRing: Boolean, share: () -> Unit) {
  val store = TimerStore
  val over = timer.isOver(nowFor(timer))
  // A Pomodoro is named after its round.
  if (timer.pomodoro == null) Naming(timer) else if (!over) Group { Tap("Skip to the next round", R.drawable.ic_skip_next) { store.next(timer.id) } }

  if (store.others.isNotEmpty()) {
    Group(if (timer.shared) "Everyone at home can see it, change it or cancel it." else "Private: only the people it rings for can see it.", "Rings for") {
      Account.me?.household?.members?.forEach { Person(it, timer) }
      if (store.isMine(timer)) Toggle("Show to the household", timer.shared) { store.setShared(timer.id, it) } else Line("Started by", store.name(timer.owner))
    }
  }
  if (store.isMine(timer) && !over) Group(when (timer.guests) {
    0 -> "With a link or QR code, for people outside your household."
    1 -> "1 phone has it by your link."
    else -> "${timer.guests} phones have it by your link."
  }) { Tap("Share with someone else", R.drawable.ic_qr_code_2, onClick = share) }
  timer.source?.let { Group { Line("Made in", it) } }

  val new = timer.pomodoro == null && timer.label.isNotEmpty() && store.settings.presets.none { it.label == timer.label && it.total == timer.total }
  val ends = !showsRing || (timer.pomodoro != null && over)
  if (new || ends) Group {
    if (new) Tap("Save as a preset", R.drawable.ic_add) { store.save(store.settings.copy(presets = store.settings.presets + Preset(label = timer.label, total = timer.total))) }
    if (ends) CancelTap(timer)
  }
}

@Composable
private fun CancelTap(timer: HouseTimer) {
  var asking by remember { mutableStateOf(false) }
  Tap(if (timer.pomodoro == null) "Cancel timer" else "End Pomodoro", R.drawable.ic_close, MaterialTheme.colorScheme.error) { asking = !TimerStore.cancelIfAlone(timer) }
  if (asking) ConfirmCancel(timer) { asking = false }
}

@Composable
private fun Naming(timer: HouseTimer) {
  var name by rememberSaveable(timer.id) { mutableStateOf(timer.label) }
  var writing by remember { mutableStateOf(false) }
  val focus = LocalFocusManager.current
  val save by rememberUpdatedState {
    val new = name.trim().take(80)
    if (new != TimerStore.timer(timer.id)?.label && TimerStore.timer(timer.id) != null) TimerStore.rename(timer.id, new)
  }
  LaunchedEffect(timer.label) { if (!writing) name = timer.label }
  DisposableEffect(timer.id) { onDispose { if (writing) save() } }
  OutlinedTextField(name, { name = it.take(80) }, Modifier.fillMaxWidth().onFocusChanged { if (writing && !it.isFocused) save(); writing = it.isFocused },
    label = { Text("Name") }, singleLine = true, shape = RoundedCornerShape(16.dp),
    keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { focus.clearFocus() })
}

@Composable
private fun Controls(timer: HouseTimer) {
  var asking by remember { mutableStateOf(false) }
  Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
    RoundButton(null, if (timer.pomodoro == null) "Cancel" else "End", 68.dp, R.drawable.ic_close) { asking = !TimerStore.cancelIfAlone(timer) }
    Nudges(timer)
    RoundButton(null, if (timer.isReady) "Start" else if (timer.isPaused) "Resume" else "Pause", 68.dp, if (timer.isPaused) R.drawable.ic_play_arrow else R.drawable.ic_pause,
      fill = MaterialTheme.colorScheme.primaryContainer, color = MaterialTheme.colorScheme.onPrimaryContainer) { TimerStore.pauseOrResume(timer) }
  }
  if (asking) ConfirmCancel(timer) { asking = false }
}

@Composable
private fun Nudges(timer: HouseTimer) {
  val now = nowFor(timer)
  RoundButton("−1", "Take off a minute", 52.dp, enabled = timer.remaining(now) > MINUTE) { TimerStore.add(-MINUTE, timer.id) }
  RoundButton("+1", "Add a minute", 52.dp) { TimerStore.add(MINUTE, timer.id) }
  RoundButton("+5", "Add 5 minutes", 52.dp) { TimerStore.add(5 * MINUTE, timer.id) }
}

@Composable
private fun Person(member: Me.Member, timer: HouseTimer) {
  val store = TimerStore
  val isMe = member.id == Account.me?.user?.id
  val person = timer.people.find { it.id == member.id }
  val line = if (timer.isAsking(member.id)) "Asked, no answer yet" else person?.let { status(it, isMe) } ?: "Doesn’t ring"
  var leaving by remember { mutableStateOf(false) }
  // Alone on a private one, turning it off would just be cancelling.
  val canToggle = isMe && !timer.isOver(nowFor(timer)) && !(timer.rings && !store.canLeave(timer))
  // Off for a private one also hides it, so that needs a yes.
  val set = { on: Boolean -> if (on || timer.shared) store.setRings(timer.id, on) else leaving = true }
  Row(Modifier.fillMaxWidth().then(if (canToggle) Modifier.toggleable(timer.rings, role = Role.Switch, onValueChange = set) else Modifier).heightIn(min = 64.dp).padding(horizontal = 16.dp, vertical = 8.dp),
    Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
    if (!bigText) Seat(member.name, Seating.of(person, isMe))
    Column(Modifier.weight(1f)) {
      Text(if (isMe) "You" else member.name, style = MaterialTheme.typography.bodyLarge)
      Text(line, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    if (canToggle) Switch(timer.rings, null)
    if (!isMe && !timer.isAsking(member.id) && (person == null || person.dismissed))
      FilledTonalButton({ store.push(timer.id, member.id) }, Modifier.semantics { contentDescription = "Push to ${member.name}" }) { Text("Push") }
  }
  if (leaving) AlertDialog({ leaving = false }, { TextButton({ leaving = false; store.setRings(timer.id, false) }) { Text("Turn off mine") } },
    dismissButton = { TextButton({ leaving = false }) { Text("Keep it") } }, title = { Text("Turn off yours?") },
    text = { Text("It will still ring for ${store.names(store.company(timer))}. It’s private, so you won’t see it any more.") })
}

/** A timer on its own: the ring, the digits, and when it rings. */
@Composable
fun BigRing(timer: HouseTimer, modifier: Modifier = Modifier, showsPeople: Boolean = false) = BoxWithConstraints(
  modifier.fillMaxWidth().aspectRatio(1f).clearAndSetSemantics { contentDescription = timer.spoken() }, Alignment.Center) {
  val size = maxWidth
  val now = nowFor(timer)
  val over = timer.isOver(now)
  if (over) Box(Modifier.fillMaxSize().background(Alarm, CircleShape)) else Ring(timer, now, maxOf(5.dp, size * 0.03f), Modifier.fillMaxSize())
  val color = if (over) Color.Black else MaterialTheme.colorScheme.onSurface
  val quiet = if (over) Color.Black else MaterialTheme.colorScheme.onSurfaceVariant
  // It has to fit the ring, whatever the phone's text size.
  with(LocalDensity.current) {
    Column(Modifier.padding(horizontal = size * 0.12f), Arrangement.spacedBy(size * 0.01f), Alignment.CenterHorizontally) {
      val text = if (over) Length.since(timer.endsAt, now) else Length.clock(timer.remaining(now))
      Text(timer.title, fontSize = maxOf(16.dp, size * 0.072f).toSp(), lineHeight = maxOf(20.dp, size * 0.09f).toSp(), fontWeight = FontWeight.Medium, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
      Text(text, style = digits((size * if (text.length > 5) 0.18f else 0.245f).toSp()), color = if (timer.isPaused) quiet else color, maxLines = 1)
      Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        val small = maxOf(14.dp, size * 0.058f)
        if (!over && timer.endsAt != null) Symbol(if (timer.rings) R.drawable.ic_notifications else R.drawable.ic_notifications_off, modifier = Modifier.size(small), tint = quiet)
        Text(when {
          over -> "Time’s up"
          timer.isReady -> "Ready"
          timer.isPaused -> "Paused"
          else -> android.text.format.DateFormat.getTimeFormat(app).format(Date(timer.endsAt!!))
        }, fontSize = small.toSp(), lineHeight = (small * 1.2f).toSp(), color = quiet)
      }
    }
  }
  if (showsPeople) Box(Modifier.align(Alignment.BottomCenter).offset(y = -size * 0.13f)) { Company(timer, maxOf(24.dp, size * 0.09f)) }
}

// Rows in a rounded group, as in Android's own settings.

@Composable
fun Group(note: String? = null, title: String? = null, content: @Composable ColumnScope.() -> Unit) = Column {
  if (title != null) Text(title, Modifier.padding(start = 16.dp, bottom = 8.dp).semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
  Surface(Modifier.fillMaxWidth(), RoundedCornerShape(20.dp), MaterialTheme.colorScheme.surfaceContainer) { Column(content = content) }
  if (note != null) Text(note, Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
fun Line(text: String, value: String?, start: (@Composable () -> Unit)? = null, end: @Composable () -> Unit = {}) =
  Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
    start?.invoke()
    Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
    if (value != null) Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
    end()
  }

@Composable
fun Tap(text: String, icon: Int? = null, color: Color = MaterialTheme.colorScheme.primary, onClick: () -> Unit) =
  Row(Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
    if (icon != null) Symbol(icon, tint = color)
    Text(text, style = MaterialTheme.typography.bodyLarge, color = color)
  }

@Composable
fun Toggle(text: String, on: Boolean, start: (@Composable () -> Unit)? = null, change: (Boolean) -> Unit) =
  Row(Modifier.fillMaxWidth().toggleable(on, role = Role.Switch, onValueChange = change).heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
    start?.invoke()
    Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
    Switch(on, null)
  }
