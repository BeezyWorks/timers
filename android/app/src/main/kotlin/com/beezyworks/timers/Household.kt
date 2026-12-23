package com.beezyworks.timers

import android.content.Intent
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.Net
import com.beezyworks.timers.shared.andList

private val field = RoundedCornerShape(16.dp)

/** Who is at home, and the settings. Signed out, the way to sign in. */
@Composable
fun Household(back: () -> Unit, go: (String) -> Unit) {
  val me = Account.me
  val store = TimerStore
  var invite by remember(me?.household?.id) { mutableStateOf<Invite?>(null) }
  var problem by remember { mutableStateOf<String?>(null) }
  var busy by remember { mutableStateOf(false) }
  var asking by remember { mutableStateOf<String?>(null) }
  fun run(work: suspend () -> Unit) {
    if (busy) return
    busy = true
    problem = null
    scope.launchSafely({ problem = it.words }, { busy = false }, work)
  }
  LaunchedEffect(me?.user?.id) {
    problem = null
    if (Account.token != null) scope.launchSafely({ problem = it.words }) { Account.refresh() }
  }

  Page(if (me == null) "Settings" else "Household", back) {
    problem?.let { Text(it, Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.error) }
    if (me == null) SignIn() else Group("People here can push timers to each other and see the ones that aren’t private.", "People") {
      for (m in me.household.members) Line(if (m.id == me.user.id) "${m.name} (you)" else m.name, null, start = { Seat(m.name, Seating.SET, 34.dp) })
      val sent = invite
      if (sent == null) Tap("Invite someone", R.drawable.ic_person_add) { run { invite = Account.newInvite() } }
      else {
        val share = shares()
        Tap("Send the invite", R.drawable.ic_share) { share("Join my household in All the Timers. This link works once, for a week.\n${sent.url}") }
        SelectionContainer { Line("Or read out this code", sent.code) }
      }
    }

    Group(title = "Timers") {
      Tap("Presets", R.drawable.ic_timer, MaterialTheme.colorScheme.onSurface) { go("presets") }
      if (store.others.isNotEmpty()) Toggle("Show new timers to the household", store.settings.sharedByDefault) { store.save(store.settings.copy(sharedByDefault = it)) }
    }
    if (me != null) Group(if (store.settings.askFirst) "When someone pushes you a timer, you can accept it or say no." else "When someone pushes you a timer, it rings for you.") {
      Toggle("Ask me before pushed timers ring", store.settings.askFirst) { store.save(store.settings.copy(askFirst = it)) }
    }
    if (kind == "phone") Group("This phone vibrates without a sound.") { Toggle("Vibrate only", store.vibrateOnly) { store.changeVibrateOnly(it) } }

    if (me != null) {
      Group(title = "Have an invite?") {
        var code by remember(me.household.id) { mutableStateOf("") }
        Row(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
          OutlinedTextField(code, { code = it }, Modifier.weight(1f), label = { Text("Code") }, singleLine = true, shape = field,
            textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Go), keyboardActions = KeyboardActions { Account.invite = cleanCode(code) })
          TextButton({ Account.invite = cleanCode(code) }, enabled = cleanCode(code) != null) { Text("Join") }
        }
      }
      Group(title = "Rings on") {
        for (d in me.devices) Line(if (d.id == Account.deviceId) "This $kind" else d.name, if (d.canPush) null else "No push yet")
      }
      Group("Signed out, your timers still ring on this $kind.") {
        val red = MaterialTheme.colorScheme.error
        if (me.household.members.size > 1) Tap("Leave household", color = red) { asking = "leave" }
        Tap("Sign out", color = red) { run { Account.signOut() } }
      }
      Group { Tap("Delete account", color = MaterialTheme.colorScheme.error) { asking = "delete" } }
    }
    Group { Tap("About and privacy", color = MaterialTheme.colorScheme.onSurface) { go("about") } }
    if (busy) Box(Modifier.fillMaxWidth(), Alignment.Center) { CircularProgressIndicator() }
  }

  if (asking == "leave") Ask("Leave this household?", "You’ll stop getting their timers. You’ll need a new invite to come back.", "Leave", { asking = null }) { run { Account.leaveHousehold() } }
  if (asking == "delete") Ask("Delete your account?",
    "This deletes your Baderech account, for every Baderech app, and everything All the Timers keeps about you. Timers you started end for everyone else. It can’t be undone.",
    "Delete account", { asking = null }) { run { Account.delete() } }
}

@Composable
private fun Ask(title: String, text: String, yes: String, close: () -> Unit, act: () -> Unit) = AlertDialog(close,
  { TextButton({ close(); act() }) { Text(yes, color = MaterialTheme.colorScheme.error) } }, dismissButton = { TextButton(close) { Text("Not now") } }, title = { Text(title) }, text = { Text(text) })

/** Android's own share sheet. */
@Composable
fun shares(): (String) -> Unit {
  val context = LocalContext.current
  return { text -> context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null)) }
}

/** The app works without it. */
@Composable
fun SignIn() {
  val activity = LocalActivity.current as? MainActivity
  var byEmail by remember { mutableStateOf(false) }
  var email by remember { mutableStateOf("") }
  var password by remember { mutableStateOf("") }
  val busy = Account.signingIn
  val withEmail = { if (email.isNotBlank() && password.isNotEmpty()) Account.signInWith { Server.signIn(email.trim(), password) } }
  Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
    Text(if (Account.invite == null) "Sign in to have your timers on all your devices, and to ring for other people at home." else "Sign in to join the household you were invited to.",
      Modifier.fillMaxWidth().padding(bottom = 6.dp), style = MaterialTheme.typography.bodyLarge)
    WideButton("Continue with Google", { activity?.signIn("google") }, Modifier.fillMaxWidth(), !busy)
    QuietButton("Continue with Apple", { activity?.signIn("apple") }, Modifier.fillMaxWidth(), !busy)
    if (byEmail) {
      OutlinedTextField(email, { email = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.EmailAddress + ContentType.Username }, !busy, label = { Text("Email") }, singleLine = true, shape = field,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Email, imeAction = ImeAction.Next))
      OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.Password }, !busy, label = { Text("Password") }, singleLine = true, shape = field,
        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go), keyboardActions = KeyboardActions { withEmail() })
      WideButton("Sign in", withEmail, Modifier.fillMaxWidth(), !busy && email.isNotBlank() && password.isNotEmpty())
    } else TextButton({ byEmail = true }, Modifier.heightIn(min = 48.dp), !busy) { Text("Use email instead") }
    if (busy) CircularProgressIndicator()
    Account.signInProblem?.let { Text(it, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
  }
}

/** Says whose household it is, and what you'd leave, before anything changes. */
@Composable
fun Join(code: String, close: () -> Unit) {
  var preview by remember { mutableStateOf<InvitePreview?>(null) }
  var problem by remember { mutableStateOf<String?>(null) }
  var busy by remember { mutableStateOf(false) }
  LaunchedEffect(code) { try { preview = Account.preview(code) } catch (e: Problem) { problem = e.words } catch (e: java.io.IOException) { problem = e.words } }
  Middle {
    Mark(72.dp)
    val p = preview
    if (p == null) { if (problem == null) CircularProgressIndicator() }
    else if (p.alreadyMember) Text("You’re already in this household.", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
    else {
      Text("Join ${p.invitedBy}’s household?", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
      if (p.leaving.isNotEmpty()) Text("You’ll leave your household with ${p.leaving.andList()}.", color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
      WideButton("Join", {
        busy = true
        problem = null
        scope.launchSafely({ problem = it.words }, { busy = false }) { Account.accept(code); close() }
      }, Modifier.fillMaxWidth(), !busy)
    }
    problem?.let { Text(it, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
    TextButton(close, Modifier.heightIn(min = 48.dp)) { Text(if (p?.alreadyMember == false) "Not now" else "Close") }
  }
}

/** What the app is, how to get help, and the privacy policy, which is on the web so there is only one. */
@Composable
fun About(back: () -> Unit) {
  val web = LocalUriHandler.current
  Page("About", back) {
    Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
      Mark(72.dp)
      Text("All the Timers", style = MaterialTheme.typography.headlineSmall)
      Text("Version ${BuildConfig.VERSION_NAME}", color = MaterialTheme.colorScheme.onSurfaceVariant)
      Text("Named timers for a whole household. They ring as real alarms, even on silent.", textAlign = TextAlign.Center)
    }
    Group("Made by BeezyWorks.") {
      fun open(link: String) { runCatching { web.openUri(link) } }
      Tap("Help") { open("${Net.timers}/about") }
      Tap("Email us") { open("mailto:mattaniah@beezyworks.com?subject=All%20the%20Timers%20${BuildConfig.VERSION_NAME}") }
      Tap("Privacy policy") { open("${Net.timers}/privacy") }
    }
  }
}
