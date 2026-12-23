package com.beezyworks.timers

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.provider.AlarmClock
import android.widget.Toast
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.SECOND

/**
 * "Hey Google, set a 5 minute timer", if the phone uses this app for timers. Any app that may set alarms can ask for one
 * the same way. It has no screen of its own.
 */
class VoiceActivity : Activity() {
  override fun onCreate(state: Bundle?) {
    super.onCreate(state)
    val open = Intent(this, MainActivity::class.java)
    when (intent.action) {
      AlarmClock.ACTION_SET_TIMER -> {
        val length = intent.getIntExtra(AlarmClock.EXTRA_LENGTH, 0) * SECOND
        val label = intent.getStringExtra(AlarmClock.EXTRA_MESSAGE).orEmpty().trim().take(80)
        if (length <= 0) startActivity(open.putExtra("show", "new"))
        else {
          TimerStore.start(label, length)
          if (intent.getBooleanExtra(AlarmClock.EXTRA_SKIP_UI, false)) Toast.makeText(this, "${label.ifEmpty { "Timer" }} set for ${Length.short(length)}", Toast.LENGTH_SHORT).show()
          else startActivity(open)
        }
      }
      AlarmClock.ACTION_DISMISS_TIMER -> TimerStore.mine.filter { it.isOver() }.forEach { TimerStore.dismiss(it.id) }
      else -> startActivity(open)
    }
    finish()
  }
}
