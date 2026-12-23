package com.beezyworks.timers.shared

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.PowerManager
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log

/** The noise and the shaking, until told to stop. It counts as an alarm, so it comes through silent mode. */
class Ringer(private val context: Context) {
  private var player: MediaPlayer? = null
  private var awake: PowerManager.WakeLock? = null
  private val vibrator: Vibrator =
    if (Build.VERSION.SDK_INT >= 31) context.getSystemService(VibratorManager::class.java).defaultVibrator
    else @Suppress("DEPRECATION") context.getSystemService(Vibrator::class.java)

  fun start(quiet: Boolean) {
    if (awake != null) return
    awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "timers:ring").apply { acquire(Alarms.RING_FOR) }
    val effect = VibrationEffect.createWaveform(longArrayOf(0, 500, 500), 0)
    if (Build.VERSION.SDK_INT >= 33) vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
    else @Suppress("DEPRECATION") vibrator.vibrate(effect, sound)
    if (!quiet) play()
  }

  fun stop() {
    vibrator.cancel()
    player?.release()
    player = null
    awake?.let { if (it.isHeld) it.release() }
    awake = null
  }

  private val sound = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()

  /** The alarm sound the person chose for their phone. Before the first unlock that may be out of reach, so there is one of our own. */
  private fun play() {
    val theirs = runCatching { RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_ALARM) }.getOrNull()
    player = theirs?.let { uri -> tryToPlay { setDataSource(context, uri) } }
      ?: tryToPlay { context.resources.openRawResourceFd(R.raw.ring).use { setDataSource(it.fileDescriptor, it.startOffset, it.length) } }
  }

  private fun tryToPlay(source: MediaPlayer.() -> Unit): MediaPlayer? {
    val new = MediaPlayer()
    return try {
      new.apply {
        setAudioAttributes(sound)
        source()
        isLooping = true
        prepare()
        start()
      }
    } catch (e: Exception) {
      Log.w("Timers", "couldn't play the alarm sound", e)
      new.release()
      null
    }
  }
}
