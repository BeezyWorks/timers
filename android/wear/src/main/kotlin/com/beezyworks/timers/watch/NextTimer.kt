package com.beezyworks.timers.watch

import android.content.ComponentName
import android.graphics.drawable.Icon
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountDownTimeReference
import androidx.wear.watchface.complications.data.LongTextComplicationData
import androidx.wear.watchface.complications.data.MonochromaticImage
import androidx.wear.watchface.complications.data.MonochromaticImageComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import androidx.wear.watchface.complications.datasource.ComplicationDataTimeline
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.SuspendingTimelineComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.TimeInterval
import androidx.wear.watchface.complications.datasource.TimelineEntry
import com.beezyworks.timers.shared.Length
import com.beezyworks.timers.shared.MINUTE
import com.beezyworks.timers.shared.WatchBoard
import com.beezyworks.timers.shared.now
import java.time.Instant

/** The timer that rings next, on the watch face. The face counts down by itself. */
class NextTimer : SuspendingTimelineComplicationDataSourceService() {
  override fun getPreviewData(type: ComplicationType) =
    data(type, WatchBoard.Item("", "Rice", 18 * MINUTE, null, 252_000), now())

  override suspend fun onComplicationRequest(request: ComplicationRequest): ComplicationDataTimeline? {
    val type = request.complicationType
    val at = now()
    val none = data(type, Model.board.items.firstOrNull { it.end == null }, at) ?: return null
    // A stretch for each time a timer ends and the next takes its place, in steps so the ring round it empties too.
    val entries = mutableListOf<TimelineEntry>()
    var from = at
    for (item in Model.board.items.filter { (it.end ?: 0) > at }.sortedBy { it.end }) {
      val end = item.end!!
      val steps = if (type == ComplicationType.RANGED_VALUE) 12 else 1
      val length = (end - from) / steps
      if (length <= 0) continue
      for (i in 0 until steps) {
        val start = from + i * length
        entries += TimelineEntry(TimeInterval(Instant.ofEpochMilli(start), Instant.ofEpochMilli(if (i == steps - 1) end else start + length)), data(type, item, start)!!)
      }
      from = end
    }
    return ComplicationDataTimeline(none, entries)
  }

  private fun data(type: ComplicationType, item: WatchBoard.Item?, at: Long): ComplicationData? {
    fun words(text: String) = PlainComplicationText.Builder(text).build()
    val icon = MonochromaticImage.Builder(Icon.createWithResource(this, R.drawable.ic_mark)).build()
    val end = item?.end
    val left: ComplicationText = when {
      item == null -> words("Timers")
      end == null -> words(Length.clock(item.left))
      else -> TimeDifferenceComplicationText.Builder(TimeDifferenceStyle.STOPWATCH, CountDownTimeReference(Instant.ofEpochMilli(end))).build()
    }
    val says = words(if (item == null) "No timers" else item.title + if (end == null) ", paused" else "")
    val tap = WristAlarm.openApp()
    return when (type) {
      ComplicationType.RANGED_VALUE -> RangedValueComplicationData.Builder(item?.fraction(at) ?: 0f, 0f, 1f, says)
        .setText(left).setMonochromaticImage(icon).setTapAction(tap).build()
      ComplicationType.SHORT_TEXT -> ShortTextComplicationData.Builder(left, says).setMonochromaticImage(icon).setTapAction(tap).build()
      ComplicationType.LONG_TEXT -> (if (item == null) LongTextComplicationData.Builder(words("No timers"), says) else LongTextComplicationData.Builder(left, says).setTitle(words(item.title)))
        .setMonochromaticImage(icon).setTapAction(tap).build()
      ComplicationType.MONOCHROMATIC_IMAGE -> MonochromaticImageComplicationData.Builder(icon, says).setTapAction(tap).build()
      else -> null
    }
  }

  companion object {
    fun update() = ComplicationDataSourceUpdateRequester.create(app, ComponentName(app, NextTimer::class.java)).requestUpdateAll()
  }
}
