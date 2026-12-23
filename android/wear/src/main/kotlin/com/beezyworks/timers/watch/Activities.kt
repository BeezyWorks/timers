package com.beezyworks.timers.watch

import android.Manifest
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import com.beezyworks.timers.shared.WatchAsk
import com.beezyworks.timers.shared.WatchAsk.What
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
  private val askToNotify = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

  override fun onCreate(state: Bundle?) {
    installSplashScreen()
    super.onCreate(state)
    val demo = if (BuildConfig.DEBUG) intent.getStringExtra("demo")?.split(",") else null
    if (demo != null) Model.loadDemo(demo)
    if (state == null && demo == null && Build.VERSION.SDK_INT >= 33) askToNotify.launch(Manifest.permission.POST_NOTIFICATIONS)
    scope.launch { WatchServer.register() }
    val start = if (BuildConfig.DEBUG) intent.getStringExtra("show") else null
    setContent { Theme { App(start ?: "list") } }
  }

  override fun onStart() {
    super.onStart()
    Model.ask(WatchAsk(What.LOOK))
    WristAlarm.arrange()
  }
}

/** Comes up by itself when a timer ends, over the watch face. */
class RingActivity : ComponentActivity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    setContent {
      Theme {
        var ringing by remember { mutableStateOf(WristAlarm.ringing()) }
        LaunchedEffect(Unit) { while (true) { ringing = WristAlarm.ringing(); delay(250) } }
        // Going back must not hide a ring that goes on. The buttons end it.
        BackHandler {}
        val item = ringing.firstOrNull()
        LaunchedEffect(item == null, Model.busy, Model.problem) { if (item == null && !Model.busy && Model.problem == null) finish() }
        if (item != null) Ringing(item)
        Problem()
      }
    }
  }
}
