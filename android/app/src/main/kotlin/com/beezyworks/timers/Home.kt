package com.beezyworks.timers

import android.content.Intent
import android.os.Build
import android.provider.Settings as Android
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.VerticalDivider
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.now
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The main screen: what's ringing, what's running, and one-tap starts. A list on a phone, big rings on a tablet. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Home(go: (String) -> Unit) = BoxWithConstraints {
  val store = TimerStore
  var selected by rememberSaveable { mutableStateOf<String?>(null) }
  LifecycleResumeEffect(Unit) {
    Notes.isShown = true
    onPauseOrDispose { Notes.isShown = false }
  }
  // Goes up when a timer ends, to move it to the ringing ones.
  var ends by remember { mutableIntStateOf(0) }
  LaunchedEffect(store.timers) {
    ends++
    while (true) {
      val next = store.timers.mapNotNull { it.endsAt }.filter { it > now() }.minOrNull() ?: break
      delay(next - now() + 20)
      ends++
    }
  }
  val (ringing, running) = remember(store.timers, ends) { store.mine.partition { it.isOver() } }
  val haptic = LocalHapticFeedback.current
  LaunchedEffect(ringing.size) { if (ringing.isNotEmpty()) haptic.performHapticFeedback(HapticFeedbackType.Reject) }
  LaunchedEffect(store.timers) { if (selected != null && store.timer(selected!!) == null) selected = null }

  // The biggest text needs the plain list even on a tablet.
  val roomy = maxWidth >= 600.dp && maxHeight >= 480.dp && !bigText
  val hasRail = roomy && maxWidth >= 840.dp
  val low = maxHeight < 480.dp
  val strip = store.timers.isNotEmpty() && !hasRail && !bigText
  val toggle = { t: HouseTimer -> selected = if (selected == t.id && roomy) null else t.id }

  Row {
    Scaffold(Modifier.weight(1f),
      topBar = {
        TopAppBar({ Text("Timers", style = MaterialTheme.typography.headlineSmall) }, actions = {
          IconButton({ go("settings") }) { Symbol(R.drawable.ic_group, if (Account.me == null) "Settings and sign-in" else "Household and settings") }
        })
      },
      floatingActionButton = {
        FloatingActionButton({ go("new") }, shape = RoundedCornerShape(20.dp), containerColor = MaterialTheme.colorScheme.primaryContainer) {
          Symbol(R.drawable.ic_add, "New timer", Modifier.size(28.dp))
        }
      },
      bottomBar = { if (strip) StartStrip(low) { go("presets") } },
    ) { inside ->
      var pulling by remember { mutableStateOf(false) }
      val scope = rememberCoroutineScope()
      // Lists run on under Android's own bar, unless the strip is there.
      val under = if (strip) 0.dp else inside.calculateBottomPadding()
      Row(Modifier.padding(top = inside.calculateTopPadding(), bottom = inside.calculateBottomPadding() - under)) {
        if (hasRail) {
          StartPad(Modifier.width(320.dp).fillMaxHeight().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 8.dp)) { go("presets") }
          VerticalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
        }
        PullToRefreshBox(pulling, { pulling = true; scope.launch { store.refresh(); pulling = false } }, Modifier.fillMaxSize()) {
          if (roomy) Board(ringing, running, hasRail, selected, under, toggle) { go("presets") }
          else LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 4.dp, 16.dp, 96.dp + under), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(ringing, { it.id }) { RingingCard(it, Modifier.animateItem()) { toggle(it) } }
            items(store.offers, { it.id }) { OfferCard(it, Modifier.animateItem()) }
            item("notices") { Notices() }
            items(running, { it.id }) { t -> TimerCard(t, Modifier.animateItem()) { toggle(t) } }
            items(store.household, { it.id }) { t -> HouseholdCard(t, Modifier.animateItem()) { toggle(t) } }
            if (!strip) item("pad") { Box(Modifier.fillMaxWidth().padding(top = 16.dp), Alignment.Center) { StartPad { go("presets") } } }
          }
        }
      }
    }
    if (roomy) selected?.let { id ->
      VerticalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f))
      Surface(Modifier.width(360.dp).fillMaxHeight()) { Manage(id, showsRing = false) { selected = null } }
    }
  }
  if (!roomy) selected?.let { id -> Sheet({ selected = null }) { Manage(id) { selected = null } } }
}

/** The tablet's timers: rings big enough to read across a kitchen, with the starts always beside them. */
@Composable
private fun Board(ringing: List<HouseTimer>, running: List<HouseTimer>, hasRail: Boolean, selected: String?, under: Dp, open: (HouseTimer) -> Unit, edit: () -> Unit) = BoxWithConstraints {
  val store = TimerStore
  val room = maxWidth - 56.dp
  // A few timers get big rings. More make them smaller, but never too small to read from the stove.
  fun columns(count: Int, least: Dp) = minOf(count, maxOf(1, ((room + 24.dp) / (least + 24.dp)).toInt()))
  val cards = columns(ringing.size + store.offers.size, 320.dp).coerceAtLeast(1)
  val rings = columns(running.size, 230.dp).coerceAtLeast(1)
  LazyVerticalGrid(GridCells.Fixed(cards * rings), Modifier.fillMaxSize(), contentPadding = PaddingValues(28.dp, 12.dp, 28.dp, 96.dp + under),
    horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(28.dp)) {
    val whole: androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope.() -> GridItemSpan = { GridItemSpan(maxLineSpan) }
    item("notices", whole) { Notices() }
    items(ringing, { it.id }, { GridItemSpan(rings) }) { RingingCard(it, Modifier.animateItem()) { open(it) } }
    items(store.offers, { it.id }, { GridItemSpan(rings) }) { OfferCard(it, Modifier.animateItem()) }
    items(running, { it.id }, { GridItemSpan(cards) }) { t -> RingCard(t, selected == t.id, Modifier.animateItem()) { open(t) } }
    if (store.mine.isEmpty()) {
      if (hasRail) item("none", whole) {
        Column(Modifier.fillMaxWidth().padding(top = 160.dp), Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
          Mark(56.dp)
          Text("No timers", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge)
          Text("Tap a time to start one.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
      } else if (store.timers.isEmpty()) item("pad", whole) { Box(Modifier.fillMaxWidth(), Alignment.TopCenter) { StartPad(edit = edit) } }
    }
    if (store.household.isNotEmpty()) {
      item("silent", whole) { Text("Silent for you", Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium) }
      items(store.household, { it.id }, { GridItemSpan(maxLineSpan) }) { t -> HouseholdCard(t, Modifier.animateItem()) { open(t) } }
    }
  }
}

@Composable
private fun RingCard(timer: HouseTimer, isSelected: Boolean, modifier: Modifier, open: () -> Unit) {
  var asking by remember { mutableStateOf(false) }
  val cancel = { asking = !TimerStore.cancelIfAlone(timer) }
  Column(modifier.fillMaxWidth(), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
    Box(Modifier.width(400.dp)) {
      WithMenu(timer, open, cancel, CircleShape, if (isSelected) MaterialTheme.colorScheme.surfaceContainerHigh else MaterialTheme.colorScheme.surface) { BigRing(timer, showsPeople = true) }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
      RoundButton(null, "${if (timer.linkFrom == null) "Cancel" else "Remove"} ${timer.title}", 60.dp, R.drawable.ic_close, onClick = cancel)
      if (timer.linkFrom == null) {
        MinuteOrSkip(timer, 60.dp)
        RoundButton(null, (if (timer.isReady) "Start " else if (timer.isPaused) "Resume " else "Pause ") + timer.title, 60.dp, if (timer.isPaused) R.drawable.ic_play_arrow else R.drawable.ic_pause,
          fill = MaterialTheme.colorScheme.secondaryContainer, color = MaterialTheme.colorScheme.onSecondaryContainer) { TimerStore.pauseOrResume(timer) }
      }
    }
  }
  if (asking) ConfirmCancel(timer) { asking = false }
}

/** Things a person should know about, each on one line. */
@Composable
private fun Notices() {
  val context = LocalContext.current
  var alarms by remember { mutableStateOf(true) }
  var notes by remember { mutableStateOf(true) }
  var full by remember { mutableStateOf(true) }
  // They may have been changed in Settings a moment ago.
  LifecycleResumeEffect(Unit) {
    alarms = AlarmBook.isAllowed
    notes = Notes.isRingingAllowed
    full = Notes.isFullScreenAllowed
    onPauseOrDispose {}
  }
  fun settings(action: String) = context.startActivity(Intent(action).setData("package:${context.packageName}".toUri()))
  Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    if (!alarms && Build.VERSION.SDK_INT >= 31 || Demo.notice("alarms"))
      Notice(R.drawable.ic_notifications_off, "Timers can’t ring on this $kind.", "Allow alarms") { settings(Android.ACTION_REQUEST_SCHEDULE_EXACT_ALARM) }
    if (!notes || Demo.notice("pushes"))
      Notice(R.drawable.ic_notifications_off, "Notifications are off, so a timer that rings on this $kind can’t show its Stop button.", "Open settings") {
        context.startActivity(Intent(Android.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Android.EXTRA_APP_PACKAGE, context.packageName))
      }
    if (notes && !full && Build.VERSION.SDK_INT >= 34)
      Notice(R.drawable.ic_notifications_off, "Ringing timers can’t light up the lock screen.", "Allow it") { settings(Android.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT) }
    if (TimerStore.isOffline || Demo.notice("offline"))
      Notice(R.drawable.ic_wifi_off, "No signal. Timers still ring here. Others will get your changes once you’re back.")
  }
}

@Composable
private fun Notice(icon: Int, text: String, action: String? = null, act: () -> Unit = {}) =
  Surface(Modifier.fillMaxWidth(), RoundedCornerShape(20.dp), MaterialTheme.colorScheme.surfaceContainerHigh) {
    Row(Modifier.padding(start = 16.dp, top = 14.dp, end = 16.dp, bottom = if (action == null) 14.dp else 2.dp), Arrangement.spacedBy(14.dp)) {
      Symbol(icon, tint = MaterialTheme.colorScheme.tertiary)
      Column {
        Text(text, style = MaterialTheme.typography.bodyMedium)
        if (action != null) TextButton(act, Modifier.heightIn(min = 48.dp), contentPadding = PaddingValues(0.dp)) { Text(action) }
      }
    }
  }

/** Shows what went wrong, over whatever is on screen. */
@Composable
fun Problems() {
  val problem = TimerStore.problem ?: return
  val haptic = LocalHapticFeedback.current
  LaunchedEffect(problem) { haptic.performHapticFeedback(HapticFeedbackType.Reject) }
  val close = { TimerStore.problem = null }
  AlertDialog(close, { TextButton(close) { Text("OK") } }, text = { Text(problem) })
}
