package com.beezyworks.timers

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE

/** A screen with a title, and maybe one big button under it all. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Page(title: String, back: () -> Unit, closes: Boolean = false, button: (@Composable (Modifier) -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) = Scaffold(
  Modifier.imePadding(),
  topBar = { TopAppBar({ Text(title) }, navigationIcon = { if (closes) CloseButton(back) else BackButton(back) }) },
  bottomBar = { if (button != null) Box(Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 20.dp, vertical = 12.dp), Alignment.Center) { button(Modifier.fillMaxWidth().widthIn(max = 480.dp)) } },
) { inside ->
  Box(Modifier.padding(inside).fillMaxWidth(), Alignment.TopCenter) {
    Column(Modifier.widthIn(max = 640.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(PaddingValues(16.dp, 4.dp, 16.dp, 24.dp)), Arrangement.spacedBy(20.dp), content = content)
  }
}

@Composable
fun NewTimer(back: () -> Unit) {
  val store = TimerStore
  var length by rememberSaveable { mutableLongStateOf(app.prefs.getLong("lastLength", 5 * MINUTE)) }
  var name by rememberSaveable { mutableStateOf("") }
  var shared by rememberSaveable { mutableStateOf(store.settings.sharedByDefault) }
  var people by rememberSaveable { mutableStateOf(listOf<String>()) }
  var keep by rememberSaveable { mutableStateOf(false) }

  Page("New timer", back, closes = true, button = { modifier ->
    WideButton("Start", {
      if (store.start(name.trim(), length, shared, people) != null) {
        app.prefs.edit { putLong("lastLength", length) }
        if (keep && name.isNotBlank()) store.save(store.settings.copy(presets = store.settings.presets + Preset(label = name.trim(), total = length)))
        back()
      }
    }, modifier, enabled = length > 0)
  }) {
    Keypad(length) { length = it }
    NameField(name) { name = it }
    if (name.isNotBlank()) Group { Toggle("Save as a preset", keep) { keep = it } }
    if (store.others.isNotEmpty()) Group(if (shared) "Everyone at home can see it. It only rings for you and the people you pick." else "Private: only the people it rings for can see it.") {
      for (p in store.others) Toggle("Ring for ${p.name}", p.id in people, { Seat(p.name, if (p.id in people) Seating.SET else Seating.OUT, 34.dp) }) {
        people = if (it) people + p.id else people - p.id
      }
      Toggle("Show to the household", shared) { shared = it }
    }
  }
}

@Composable
fun NameField(name: String, change: (String) -> Unit) = OutlinedTextField(name, { change(it.take(80)) }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true,
  shape = RoundedCornerShape(16.dp), keyboardOptions = KeyboardOptions(KeyboardCapitalization.Sentences, imeAction = ImeAction.Done))

/** Hours, minutes and seconds, typed from the right as in Android's own clock. The first digit replaces what was there. */
@Composable
fun Keypad(length: Long, change: (Long) -> Unit) {
  var typed by rememberSaveable { mutableStateOf(digitsOf(length)) }
  var fresh by rememberSaveable { mutableStateOf(true) }
  val haptic = LocalHapticFeedback.current
  fun type(new: String) {
    haptic.performHapticFeedback(HapticFeedbackType.KeyboardTap)
    typed = new.trimStart('0').take(6)
    fresh = false
    change(lengthOf(typed))
  }
  val shown = typed.padStart(6, '0')
  Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(18.dp), Alignment.CenterHorizontally) {
    val on = MaterialTheme.colorScheme.primary
    val off = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
    val scale = LocalDensity.current.fontScale.coerceAtMost(1.15f) / LocalDensity.current.fontScale
    Text(buildAnnotatedString {
      for ((i, unit) in listOf("h", "m", "s").withIndex()) {
        val lit = typed.length > 4 - i * 2
        withStyle(SpanStyle(color = if (lit) on else off)) {
          append(shown.substring(i * 2, i * 2 + 2))
          withStyle(SpanStyle(fontSize = 22.sp * scale)) { append(unit + if (i < 2) "  " else "") }
        }
      }
    }, Modifier.clearAndSetSemantics { contentDescription = Length.spoken(length); liveRegion = LiveRegionMode.Polite }, style = digits(54.sp * scale), maxLines = 1)
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
      for (row in listOf(listOf("1", "2", "3"), listOf("4", "5", "6"), listOf("7", "8", "9"), listOf("00", "0", ""))) Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        for (key in row) Surface({ type(if (key.isEmpty()) (if (fresh) "" else typed.dropLast(1)) else if (fresh) key else if (typed.length + key.length > 6) typed else typed + key) },
          Modifier.size(84.dp, 62.dp).semantics { contentDescription = key.ifEmpty { "Delete" } }, shape = CircleShape,
          color = if (key.isEmpty()) MaterialTheme.colorScheme.secondaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh,
          contentColor = if (key.isEmpty()) MaterialTheme.colorScheme.onSecondaryContainer else MaterialTheme.colorScheme.onSurface) {
          Box(contentAlignment = Alignment.Center) {
            if (key.isEmpty()) Symbol(R.drawable.ic_backspace) else Text(key, Modifier.clearAndSetSemantics {}, fontSize = 26.sp * scale)
          }
        }
      }
    }
  }
}

private fun digitsOf(ms: Long): String { val s = ms / 1000; return "%d%02d%02d".format(s / 3600, s / 60 % 60, s % 60).trimStart('0') }
private fun lengthOf(digits: String): Long {
  val (h, m, s) = digits.padStart(6, '0').chunked(2).map { it.toLong() }
  return (h * 3600 + m * 60 + s) * 1000
}
