package com.beezyworks.timers

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.text.format.DateFormat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.beezyworks.timers.shared.Alarms
import com.beezyworks.timers.shared.Entry
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.Wish
import com.beezyworks.timers.shared.now
import java.util.Date

/** Everything the app shows outside itself: the countdowns, what is ringing, and what other people did. */
object Notes {
  private const val RUNNING = "running"
  private const val RINGING = "ringing"
  private const val PEOPLE = "people"
  private const val PEOPLE_QUIET = "people-quiet"
  private const val NEWS = "news"
  /** The first one ringing, which keeps the service alive. */
  const val RING_ID = 1
  private const val RUNNING_ID = 2
  private const val PEOPLE_ID = 3
  private const val NEWS_ID = 4
  private const val MORE_RINGING_ID = 5
  private const val ORANGE = 0xFFFF9F0A.toInt()

  /** A screen that shows what is ringing is open. */
  var isShown = false

  private val manager get() = NotificationManagerCompat.from(app)

  fun makeChannels() {
    fun channel(id: String, name: String, importance: Int, about: String, more: NotificationChannel.() -> Unit = {}) =
      NotificationChannel(id, name, importance).apply { description = about; more() }
    val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build()
    app.getSystemService(NotificationManager::class.java).createNotificationChannels(listOf(
      // The service makes the noise, as an alarm.
      channel(RINGING, "Ringing timers", NotificationManager.IMPORTANCE_HIGH, "Stop a timer when it ends") {
        setSound(null, null); enableVibration(false); setBypassDnd(true); lockscreenVisibility = Notification.VISIBILITY_PUBLIC
      },
      channel(RUNNING, "Running timers", NotificationManager.IMPORTANCE_LOW, "Countdowns you can pause from here") {
        setShowBadge(false); lockscreenVisibility = Notification.VISIBILITY_PUBLIC
      },
      channel(PEOPLE, "Timers from other people", NotificationManager.IMPORTANCE_HIGH, "When someone gives or offers you a timer") {
        setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION), sound); enableVibration(true)
      },
      channel(PEOPLE_QUIET, "Timers from other people, vibrate only", NotificationManager.IMPORTANCE_HIGH, "Used while Vibrate only is on") {
        setSound(null, null); enableVibration(true)
      },
      channel(NEWS, "Stopped elsewhere", NotificationManager.IMPORTANCE_LOW, "When a timer set here is stopped on another device") { setShowBadge(false) },
    ))
  }

  /** The person can see and hear what we post. */
  val isAllowed get() = manager.areNotificationsEnabled()
  /** Android may show a ring on the lock screen. */
  val isFullScreenAllowed get() = Build.VERSION.SDK_INT < 34 || manager.canUseFullScreenIntent()
  val isRingingAllowed get() = isAllowed && manager.getNotificationChannel(RINGING)?.importance != NotificationManager.IMPORTANCE_NONE

  fun openApp(): PendingIntent = PendingIntent.getActivity(
    app, 0, Intent(app, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)

  private fun base(channel: String, title: String) = NotificationCompat.Builder(app, channel)
    .setSmallIcon(R.drawable.ic_mark).setColor(ORANGE).setContentTitle(title).setContentIntent(openApp())

  private fun NotificationCompat.Builder.button(icon: Int, name: String, act: Act, wish: Wish) =
    addAction(NotificationCompat.Action.Builder(icon, name, act.pending(wish)).setShowsUserInterface(false).build())

  private fun post(id: Int, tag: String?, note: Notification) {
    try { manager.notify(tag, id, note) } catch (e: SecurityException) { /* Turned off. The app's own screen says so. */ }
  }

  /** A countdown, on the lock screen too. On Android 16 and later it is also a chip in the status bar. */
  fun running(entry: Entry) {
    val wish = entry.wish
    val note = base(RUNNING, wish.title).setOngoing(true).setOnlyAlertOnce(true).setSilent(true).setRequestPromotedOngoing(true)
      .setCategory(NotificationCompat.CATEGORY_STOPWATCH).setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
    val ends = wish.endsAt
    if (ends != null) {
      note.setWhen(ends).setShowWhen(true).setUsesChronometer(true).setChronometerCountDown(true)
        .setContentText("Rings at ${DateFormat.getTimeFormat(app).format(Date(ends))}" + if (entry.watchRings) " on your watch" else "")
    } else {
      note.setShowWhen(false).setContentText("Paused with ${Length.clock(wish.left ?: 0)} left").setShortCriticalText("Paused")
    }
    if (!wish.guest) {
      if (ends != null) note.button(R.drawable.ic_pause, "Pause", Act.PAUSE, wish) else note.button(R.drawable.ic_play_arrow, "Resume", Act.RESUME, wish)
      if (wish.pomodoro == null) note.button(R.drawable.ic_add, "+1 min", Act.ADD, wish)
      else note.button(R.drawable.ic_skip_next, "Skip", Act.NEXT, wish).button(R.drawable.ic_close, "End", Act.CANCEL, wish)
    }
    post(RUNNING_ID, wish.id, note.build())
  }
  fun clearRunning(id: String) = manager.cancel(id, RUNNING_ID)

  /** Time's up, in the words the app itself uses. */
  fun ringing(entry: Entry, loud: Boolean = false, again: Boolean = false): Notification {
    val wish = entry.wish
    val full = PendingIntent.getActivity(
      app, 1, Intent(app, RingActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE)
    val note = base(if (loud) PEOPLE else RINGING, wish.title).setContentText("Time’s up").setOngoing(true).setOnlyAlertOnce(!loud && !again)
      // A banner would cover the same buttons in the app.
      .setSilent(isShown)
      .setCategory(NotificationCompat.CATEGORY_ALARM).setPriority(NotificationCompat.PRIORITY_MAX).setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
      .setColorized(true).setFullScreenIntent(full, true).setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
      // Swiping it away has to mean Stop, or it would ring on with no button.
      .setDeleteIntent(Act.DISMISS.pending(wish)).setLocalOnly(true)
      .button(R.drawable.ic_stop, if (wish.others && wish.pomodoro == null) "Stop mine" else "Stop", Act.DISMISS, wish)
    wish.endsAt?.let { note.setWhen(it).setShowWhen(true).setUsesChronometer(true) }
    if (!wish.guest) {
      val round = wish.pomodoro
      if (round != null) note.button(R.drawable.ic_play_arrow, round.startNext, Act.NEXT, wish)
      else if (wish.others) note.button(R.drawable.ic_stop, "Stop all", Act.CANCEL, wish)
      else note.button(R.drawable.ic_add, "+1 min", Act.ADD, wish)
    }
    return note.build()
  }

  /** The others, while one of them holds the service. */
  fun moreRinging(entry: Entry) = post(MORE_RINGING_ID, entry.wish.id, ringing(entry))
  fun clearMoreRinging(id: String) = manager.cancel(id, MORE_RINGING_ID)
  /** Android wouldn't let the service start, so the notification has to make the noise. */
  fun ringingAlone(entry: Entry) = post(MORE_RINGING_ID, entry.wish.id, ringing(entry, loud = true))

  /** For the moment before the service knows what rings. */
  fun placeholder(): Notification = base(RINGING, "Time’s up").setSilent(true).build()

  /** Someone gave this person a timer, or something they asked for didn't work. */
  fun people(id: String, title: String, text: String, endsAt: Long? = null) = post(PEOPLE_ID, id, person(title, text)
    .apply { if (endsAt != null) setTimeoutAfter(maxOf(1, endsAt - now())) }.build())

  fun offer(id: String, title: String, text: String) {
    val wish = Wish(id)
    post(PEOPLE_ID, id, person(title, text)
      .button(R.drawable.ic_check, "Accept", Act.ACCEPT, wish).button(R.drawable.ic_close, "No thanks", Act.DECLINE, wish).build())
  }
  fun clearPeople(id: String) = manager.cancel(id, PEOPLE_ID)

  private fun person(title: String, text: String) = base(if (AlarmBook.vibrateOnly) PEOPLE_QUIET else PEOPLE, title).setContentText(text)
    .setStyle(NotificationCompat.BigTextStyle().bigText(text)).setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_HIGH)
    .setCategory(NotificationCompat.CATEGORY_REMINDER)

  fun news(id: String, title: String, text: String) =
    post(NEWS_ID, id, base(NEWS, title).setContentText(text).setAutoCancel(true).setSilent(true).setTimeoutAfter(Alarms.RING_FOR).build())
}
