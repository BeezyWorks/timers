package com.beezyworks.timers

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.andList
import kotlinx.coroutines.delay

// The few pieces every screen shares.

/** Solid orange, always with black on it: the main button, and anything ringing. */
val Alarm = Color(0xFFFF9F0A)

private val light = lightColorScheme(
  // Orange that stays readable as text, and the brighter one of rings and symbols.
  primary = Color(0xFFB04300), onPrimary = Color.White, tertiary = Color(0xFFF07800), onTertiary = Color.Black,
  primaryContainer = Alarm, onPrimaryContainer = Color.Black, secondaryContainer = Color(0xFFFFE0BF), onSecondaryContainer = Color(0xFF7A2E00),
  background = Color.White, onBackground = Color(0xFF1A1918), surface = Color.White, onSurface = Color(0xFF1A1918), onSurfaceVariant = Color(0xFF5F5B57),
  surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF6F5F4), surfaceContainer = Color(0xFFF2F0EF), surfaceContainerHigh = Color(0xFFEAE8E6),
  surfaceContainerHighest = Color(0xFFE3E0DE), surfaceVariant = Color(0xFFE9E6E3), outline = Color(0xFF85807B), outlineVariant = Color(0xFFD8D4D0), surfaceTint = Color.Transparent,
)
private val dark = darkColorScheme(
  primary = Alarm, onPrimary = Color.Black, tertiary = Alarm, onTertiary = Color.Black,
  primaryContainer = Alarm, onPrimaryContainer = Color.Black, secondaryContainer = Color(0xFF4A2F08), onSecondaryContainer = Color(0xFFFFC36B),
  background = Color(0xFF11100F), onBackground = Color(0xFFEDEAE7), surface = Color(0xFF11100F), onSurface = Color(0xFFEDEAE7), onSurfaceVariant = Color(0xFFABA59F),
  surfaceContainerLowest = Color(0xFF0B0A0A), surfaceContainerLow = Color(0xFF1A1918), surfaceContainer = Color(0xFF201E1D), surfaceContainerHigh = Color(0xFF2B2927),
  surfaceContainerHighest = Color(0xFF373432), surfaceVariant = Color(0xFF373432), outline = Color(0xFF8E8882), outlineVariant = Color(0xFF423E3B), surfaceTint = Color.Transparent,
)

@Composable
fun Theme(content: @Composable () -> Unit) = MaterialTheme(if (isSystemInDarkTheme()) dark else light, content = content)

/** The biggest text needs things under each other instead of side by side. */
val bigText @Composable get() = LocalDensity.current.fontScale >= 1.5f

/** Digits that don't jump about as they count. */
fun digits(size: TextUnit) = TextStyle(fontSize = size, lineHeight = size * 1.12f, fontWeight = FontWeight.Light, fontFeatureSettings = "tnum")

@Composable
fun Symbol(@DrawableRes icon: Int, description: String? = null, modifier: Modifier = Modifier, tint: Color = LocalContentColor.current) =
  Icon(painterResource(icon), description, modifier, tint)

/** The time, changing on the timer's own seconds, so the digits change exactly as it counts. */
@Composable
fun nowFor(timer: HouseTimer): Long = nowFor(timer.endsAt)

@Composable
fun nowFor(end: Long?): Long {
  var now by remember(end) { mutableLongStateOf(System.currentTimeMillis()) }
  LaunchedEffect(end) {
    while (end != null) {
      now = System.currentTimeMillis()
      delay(Math.floorMod(end - now, 1000L).let { if (it < 5) it + 1000 else it })
    }
  }
  return now
}

/** What is left, as an arc that empties clockwise from the top. */
@Composable
fun Ring(timer: HouseTimer, now: Long, width: Dp, modifier: Modifier = Modifier) {
  // A second ahead, because it takes that second to get there.
  val left by animateFloatAsState(timer.fraction(if (timer.isPaused) now else now + 1000), tween(if (timer.isPaused) 200 else 1000, easing = LinearEasing), label = "ring")
  val track = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f)
  val color = if (timer.isPaused) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.tertiary
  Canvas(modifier) {
    val stroke = Stroke(width.toPx(), cap = StrokeCap.Round)
    val inset = width.toPx() / 2
    drawCircle(track, size.minDimension / 2 - inset, style = Stroke(width.toPx()))
    if (left > 0) drawArc(color, -90f + 360 * (1 - left), 360 * left, false, Offset(inset, inset), Size(size.width - inset * 2, size.height - inset * 2), style = stroke)
  }
}

enum class Seating {
  /** Filled: it rings for them. Outlined: their phone hasn't said so yet. Grey: they stopped it. Dashed: it doesn't ring. */
  SET, WAITING, STOPPED, OUT;

  companion object {
    fun of(person: HouseTimer.Person?, isMe: Boolean) = when {
      person == null -> OUT
      person.dismissed -> STOPPED
      isMe || person.phones.any { it.isSet } -> SET
      else -> WAITING
    }
  }
}

/** Someone's initial, and whether it rings for them. */
@Composable
fun Seat(name: String, state: Seating, size: Dp = 40.dp) {
  val scheme = MaterialTheme.colorScheme
  val look = when (state) {
    Seating.SET -> Modifier.background(Alarm, CircleShape)
    Seating.WAITING -> Modifier.border(1.5.dp, scheme.tertiary, CircleShape)
    Seating.STOPPED -> Modifier.background(scheme.surfaceContainerHighest, CircleShape)
    Seating.OUT -> Modifier
  }
  Box(Modifier.size(size).then(look).clearAndSetSemantics {}, Alignment.Center) {
    if (state == Seating.OUT) Canvas(Modifier.matchParentSize()) {
      drawCircle(scheme.outline, this.size.minDimension / 2 - 1.dp.toPx(), style = Stroke(1.5.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 3.dp.toPx()))))
    }
    val text = with(LocalDensity.current) { (size * 0.46f).toSp() }
    Text(name.take(1), fontSize = text, lineHeight = text, fontWeight = FontWeight.SemiBold,
      color = when (state) { Seating.SET -> Color.Black; Seating.WAITING -> scheme.primary; else -> scheme.onSurfaceVariant })
  }
}

/** The initials of everyone else it rings for. */
@Composable
fun Company(timer: HouseTimer, size: Dp = 22.dp) {
  val people = TimerStore.company(timer)
  if (people.isEmpty()) return
  Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
    people.take(3).forEach { Seat(TimerStore.name(it.id), Seating.of(it, false), size) }
    if (people.size > 3) Text("+${people.size - 3}", color = MaterialTheme.colorScheme.onSurfaceVariant)
  }
}

/** A tall button with a short word on it. Orange with black for the one main thing on a screen. */
@Composable
fun WideButton(
  text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true,
  fill: Color = MaterialTheme.colorScheme.primaryContainer, color: Color = MaterialTheme.colorScheme.onPrimaryContainer, @DrawableRes icon: Int? = null,
) = Button(onClick, modifier.heightIn(min = 56.dp), enabled, colors = ButtonDefaults.buttonColors(fill, color), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 10.dp)) {
  if (icon != null) Symbol(icon, modifier = Modifier.padding(end = 8.dp).size(20.dp))
  Text(text, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
}

@Composable
fun QuietButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) =
  WideButton(text, onClick, modifier, enabled, MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface)

@Composable
fun BackButton(onClick: () -> Unit) = IconButton(onClick) { Symbol(R.drawable.ic_arrow_back, "Back") }
@Composable
fun CloseButton(onClick: () -> Unit) = IconButton(onClick) { Symbol(R.drawable.ic_close, "Close") }

/** The app's mark, as on its icon: a timer's ring round the two dots of a clock, which are also two people. */
@Composable
fun Mark(size: Dp) {
  val color = MaterialTheme.colorScheme.tertiary
  Canvas(Modifier.size(size).clearAndSetSemantics {}) {
    val w = this.size.width * 0.105f
    val area = Size(this.size.width - w, this.size.height - w)
    drawCircle(color.copy(alpha = 0.25f), area.width / 2, style = Stroke(w))
    drawArc(color, 0f, 270f, false, Offset(w / 2, w / 2), area, style = Stroke(w, cap = StrokeCap.Round))
    for (y in listOf(0.38f, 0.62f)) drawCircle(color, this.size.width * 0.075f, Offset(center.x, this.size.height * y))
  }
}

/** Where someone's alarm stands, in words. */
fun status(person: HouseTimer.Person, isMe: Boolean): String {
  if (person.dismissed) return "Stopped it"
  val (set, waiting) = person.phones.partition { it.isSet }
  fun names(phones: List<HouseTimer.Phone>) = phones.map { it.name }.andList()
  if (isMe) return if (AlarmBook.isAllowed && Notes.isRingingAllowed) "Set on this $kind" else "Can’t ring on this $kind"
  if (set.isEmpty()) return if (waiting.isEmpty()) "Waiting for a phone" else "Waiting for ${names(waiting)}"
  return "Set on ${names(set)}" + if (waiting.isEmpty()) "" else ", waiting for ${names(waiting)}"
}

/** All of a timer in one sentence, for someone who can't see it. */
fun HouseTimer.spoken(): String {
  val store = TimerStore
  val company = store.company(this)
  return listOfNotNull(
    title, if (isOver()) "time’s up" else "${Length.spoken(remaining())} left",
    if (isReady) "ready to start" else if (isPaused) "paused" else null,
    if (company.isEmpty()) null else "also for ${store.names(company)}",
    if (shared) "shown to the household" else null, (linkFrom ?: source)?.let { "from $it" },
  ).joinToString(", ")
}
