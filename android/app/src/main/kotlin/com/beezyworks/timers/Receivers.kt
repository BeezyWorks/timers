package com.beezyworks.timers

import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.Wish
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** Does a little work without a screen. Android allows about ten seconds. */
private fun BroadcastReceiver.work(work: suspend () -> Unit) {
  val pending = goAsync()
  scope.launch { try { withTimeoutOrNull(9_000) { work() } } finally { pending.finish() } }
}

/** A timer's alarm. The intent's action is the timer's id. */
class AlarmReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) = work { AlarmBook.fire(intent.action ?: return@work) }
}

/** The phone restarted, the app was updated, or alarms were allowed: starting the app sets every alarm again. */
class RestoreReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) = work {
    AlarmBook.restore()
    if (app.isUnlocked) TimerStore.refresh()
  }
}

/** The buttons on notifications. */
enum class Act {
  DISMISS, CANCEL, ADD, NEXT, PAUSE, RESUME, ACCEPT, DECLINE;

  fun pending(wish: Wish): PendingIntent = PendingIntent.getBroadcast(
    // Different timers' buttons need different actions, or they would share one intent.
    app, 0, Intent(app, ActReceiver::class.java).setAction("$name ${wish.id}").putExtra("step", wish.pomodoro?.step ?: -1),
    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

  /** `step` is the Pomodoro round the button was made for. */
  suspend fun run(id: String, step: Int = -1) {
    // Whatever the network does, the noise stops now.
    if (this in listOf(DISMISS, CANCEL, ADD, NEXT)) AlarmBook.hush(id)
    val store = TimerStore
    when (this) {
      ACCEPT, DECLINE -> store.answerFromNotification(id, this == ACCEPT)
      NEXT -> {
        if (store.timer(id)?.pomodoro?.step != step) store.refresh()
        // Someone else may have started it first.
        if (store.timer(id)?.pomodoro?.step == step) store.fromOutside(id) { next(id) }
      }
      else -> store.fromOutside(id) {
        when (this@Act) {
          DISMISS -> dismiss(id)
          CANCEL -> cancel(id)
          ADD -> add(MINUTE, id)
          PAUSE -> pause(id)
          else -> resume(id)
        }
      }
    }
  }
}

class ActReceiver : BroadcastReceiver() {
  override fun onReceive(context: Context, intent: Intent) {
    val (name, id) = intent.action?.split(" ")?.takeIf { it.size == 2 } ?: return
    work { Act.valueOf(name).run(id, intent.getIntExtra("step", -1)) }
  }
}

/** Sends what is waiting once there is a signal, even if the app has been closed since. */
class SendJob : JobService() {
  private var work: Job? = null

  override fun onStartJob(params: JobParameters): Boolean {
    work = scope.launch {
      TimerStore.refresh()
      jobFinished(params, TimerStore.isOffline)
    }
    return true
  }
  override fun onStopJob(params: JobParameters): Boolean { work?.cancel(); return true }

  companion object {
    private val jobs get() = app.getSystemService(JobScheduler::class.java)
    fun plan() {
      if (jobs.getPendingJob(1) != null) return
      jobs.schedule(JobInfo.Builder(1, ComponentName(app, SendJob::class.java)).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
        // By then the app has usually done it itself.
        .setMinimumLatency(5_000).setPersisted(true).build())
    }
    fun forget() = jobs.cancel(1)
  }
}
