package com.beezyworks.timers

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.beezyworks.timers.shared.Entry
import com.beezyworks.timers.shared.Length

/** What the phone shows when a timer ends and nobody is using it, over the lock screen. It knows only what the alarms know. */
class RingActivity : ComponentActivity() {
  companion object { var isShown = false; private set }
  override fun onStart() { super.onStart(); isShown = true }
  override fun onStop() { super.onStop(); isShown = false }

  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    val bars = SystemBarStyle.light(Alarm.copy(alpha = 0f).toArgb(), Alarm.toArgb())
    enableEdgeToEdge(bars, bars)
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    if (Build.VERSION.SDK_INT < 29) @Suppress("DEPRECATION") window.addFlags(WindowManager.LayoutParams.FLAG_ALLOW_LOCK_WHILE_SCREEN_ON)
    setContent {
      Theme {
        val ringing by AlarmBook.ringing.collectAsStateWithLifecycle()
        LaunchedEffect(ringing.isEmpty()) { if (ringing.isEmpty()) finish() }
        // Going back must not hide a ring that goes on. The buttons end it.
        BackHandler {}
        Surface(Modifier.fillMaxSize(), color = Alarm, contentColor = Color.Black) {
          BoxWithConstraints(Modifier.safeDrawingPadding(), Alignment.TopCenter) {
            val height = maxHeight
            Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = height).widthIn(max = 520.dp).padding(28.dp), if (ringing.size == 1) Arrangement.SpaceBetween else Arrangement.spacedBy(24.dp)) {
              ringing.forEachIndexed { i, entry ->
                if (i > 0) HorizontalDivider(color = Color.Black.copy(alpha = 0.25f))
                About(entry, alone = ringing.size == 1)
                with(entry.wish) { StopButtons(id, pomodoro, guest, !others, onOrange = true) }
              }
            }
          }
        }
      }
    }
  }
}

@Composable
private fun About(entry: Entry, alone: Boolean) = Column(Modifier.fillMaxWidth().padding(top = if (alone) 72.dp else 0.dp), Arrangement.spacedBy(8.dp), if (alone) Alignment.CenterHorizontally else Alignment.Start) {
  Text(entry.wish.title, style = if (alone) MaterialTheme.typography.displayMedium else MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, maxLines = 3,
    overflow = TextOverflow.Ellipsis, textAlign = if (alone) TextAlign.Center else TextAlign.Start)
  Text(Length.since(entry.wish.endsAt, nowFor(entry.wish.endsAt)), style = digits(if (alone) 76.sp else 42.sp), maxLines = 1)
  Text("Time’s up", style = MaterialTheme.typography.titleLarge)
}
