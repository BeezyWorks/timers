package com.beezyworks.timers

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.beezyworks.timers.shared.HouseTimer
import com.beezyworks.timers.shared.SharedTimer
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel

/** Everything down the middle, for a sheet that asks one thing. */
@Composable
fun Middle(content: @Composable ColumnScope.() -> Unit) = Box(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding(), Alignment.TopCenter) {
  Column(Modifier.widthIn(max = 420.dp).padding(start = 28.dp, end = 28.dp, bottom = 20.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally, content)
}

/** One timer, for someone outside the household: a code to scan, or a link to send. */
@Composable
fun ShareTimer(id: String) {
  var link by remember { mutableStateOf<String?>(null) }
  var problem by remember { mutableStateOf<String?>(null) }
  var tries by remember { mutableIntStateOf(0) }
  LaunchedEffect(Account.me?.user?.id, tries) {
    if (Account.me == null || link != null) return@LaunchedEffect
    problem = null
    scope.launchSafely({ problem = it.words }) { link = TimerStore.link(id) }
  }
  val share = shares()
  Middle {
    if (Account.me == null) {
      Text("Share timer", style = MaterialTheme.typography.headlineSmall)
      SignIn()
      Text("A link needs an account to come from. Whoever opens it doesn’t need one.", color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
      return@Middle
    }
    TimerStore.timer(id)?.let { Text(it.title, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center) }
    val url = link
    if (url != null) {
      val code = remember(url) { qrCode(url).asImageBitmap() }
      Image(code, "QR code for this timer’s link", Modifier.background(Color.White, RoundedCornerShape(28.dp)).padding(20.dp).size(220.dp), filterQuality = FilterQuality.None)
      WideButton("Send link", { share(url) }, Modifier.fillMaxWidth(), icon = R.drawable.ic_share)
      Text("It rings for whoever opens the link, until the timer is over. They get your changes, but can’t change it.", color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
    } else if (problem != null) {
      Text(problem!!, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
      QuietButton("Try again", { tries++ }, Modifier.fillMaxWidth())
    } else Box(Modifier.size(260.dp), Alignment.Center) { CircularProgressIndicator() }
  }
}

private fun qrCode(text: String): Bitmap {
  val bits = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 0, EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M))
  val pixels = IntArray(bits.width * bits.height) { if (bits[it % bits.width, it / bits.width]) android.graphics.Color.BLACK else android.graphics.Color.WHITE }
  return Bitmap.createBitmap(pixels, bits.width, bits.height, Bitmap.Config.ARGB_8888)
}

/** Someone's link was opened: says whose timer it is before it rings here. */
@Composable
fun OpenedLink(code: String, close: () -> Unit) {
  var shared by remember { mutableStateOf<SharedTimer?>(null) }
  var problem by remember { mutableStateOf<String?>(null) }
  var busy by remember { mutableStateOf(false) }
  LaunchedEffect(code) { try { shared = GuestLink.look(code) } catch (e: GuestLink.Failure) { problem = e.words } catch (e: Problem) { problem = e.words } }
  Middle {
    val s = shared
    if (s != null) {
      val timer = HouseTimer.of(s)
      Text("${s.from} shared a timer", color = MaterialTheme.colorScheme.onSurfaceVariant)
      BigRing(timer, Modifier.widthIn(max = 240.dp))
      if (TimerStore.timer(timer.id)?.rings == true) Text("It’s already set to ring here.")
      else if (!timer.isOver(nowFor(timer))) WideButton("Ring on this $kind", {
        busy = true
        problem = null
        scope.launchSafely({ problem = it.words }, { busy = false }) { TimerStore.join(code); close() }
      }, Modifier.fillMaxWidth(), !busy)
    } else if (problem == null) CircularProgressIndicator()
    problem?.let { Text(it, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
    TextButton(close, Modifier.heightIn(min = 48.dp)) { Text(if (s == null) "Close" else "Not now") }
  }
}
