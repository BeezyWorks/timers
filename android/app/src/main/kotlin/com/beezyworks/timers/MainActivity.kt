package com.beezyworks.timers

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.browser.auth.AuthTabIntent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.now
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
  /** A screen to open, asked for from outside. */
  private var show: String? by mutableStateOf(null)
  private val askToNotify = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}
  /** The browser's answer comes straight back here, where no other app can take it. */
  private val browser = AuthTabIntent.registerActivityResultLauncher(this) { if (it.resultCode == AuthTabIntent.RESULT_OK) it.resultUri?.let(::finishSignIn) }

  override fun onCreate(state: Bundle?) {
    installSplashScreen()
    super.onCreate(state)
    enableEdgeToEdge()
    if (state == null) {
      Demo.begin(intent)
      take(intent)
      Referrer.look()
      if (Build.VERSION.SDK_INT >= 33 && !Demo.on) askToNotify.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
    lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.STARTED) { TimerStore.keepFresh() } }

    setContent {
      Theme {
        Surface {
          val nav = rememberNavController()
          val back: () -> Unit = { nav.popBackStack() }
          val go = { route: String -> nav.navigate(route) { launchSingleTop = true } }
          LaunchedEffect(show) { show?.let { show = null; go(it) } }
          // An invite needs a sign-in first, which is on the household screen.
          LaunchedEffect(Account.invite) { if (Account.invite != null && Account.me == null) go("settings") }
          NavHost(nav, "home",
            enterTransition = { slideInHorizontally { it / 8 } + fadeIn() }, exitTransition = { fadeOut() },
            popEnterTransition = { fadeIn() }, popExitTransition = { slideOutHorizontally { it / 8 } + fadeOut() }) {
            composable("home") { Home(go) }
            composable("new") { NewTimer(back) }
            composable("settings") { Household(back, go) }
            composable("presets") { Presets(back, go) }
            composable("preset/{id}") { PresetEditor(it.arguments?.getString("id") ?: "new", back) }
            composable("pomodoro") { PomodoroEditor(back) }
            composable("about") { About(back) }
          }
          TimerStore.openedLink?.let { code -> Sheet({ TimerStore.openedLink = null }) { OpenedLink(code) { TimerStore.openedLink = null } } }
          Account.invite?.takeIf { Account.me != null }?.let { code -> Sheet({ Account.invite = null }) { Join(code) { Account.invite = null } } }
          Problems()
        }
      }
    }
  }

  override fun onStart() { super.onStart(); app.visible = true }
  override fun onStop() { super.onStop(); app.visible = false }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    take(intent)
  }

  private fun take(intent: Intent) {
    intent.getStringExtra("show")?.let { show = it }
    val url = intent.data ?: return
    if (url.scheme == Server.SCHEME && url.host == "account") return finishSignIn(url)
    GuestLink.code(url)?.let { TimerStore.openedLink = it }
    codeAfter("join", url)?.let { Account.invite = it }
  }

  fun signIn(provider: String) {
    Account.signInProblem = null
    app.prefs.edit { putLong("signInAsked", now()) }
    try { AuthTabIntent.Builder().build().launch(browser, Server.signInPage(provider), Server.SCHEME) } catch (e: ActivityNotFoundException) {
      Account.signInProblem = "This needs a browser. You can use email instead."
    }
  }

  /** Only when it was asked for here, so nobody can sign this phone in as someone else with a link. */
  private fun finishSignIn(url: Uri) {
    if (now() - app.prefs.getLong("signInAsked", 0) > 15 * MINUTE) return
    app.prefs.edit { remove("signInAsked") }
    Account.signInWith { Server.finishSignIn(url) }
  }
}
