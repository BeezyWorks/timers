import { HttpError, type Env } from './env'
import { look } from './links'

const escape = (s: string) => s.replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`)

/**
 * A timer's link, opened in a browser: it counts down here, and offers the app. On a phone with the app, the link opens
 * that instead; without it, once the app is in the App Store, the App Clip. `code` is already checked to be letters and digits.
 */
export async function timerPage(env: Env, code: string): Promise<Response> {
  const found = await look(env, code).catch((e) => {
    if (e instanceof HttpError) return null
    throw e
  })
  const nonce = crypto.randomUUID()
  const title = found ? `${found.timer.label || 'Timer'} from ${found.from}` : 'This timer is over'
  const store = env.APP_STORE_ID
  const banner = store
    ? `<meta name="apple-itunes-app" content="app-id=${store}, app-clip-bundle-id=${env.APNS_TOPIC}.Clip, app-clip-display=card">` : ''
  const get = store ? `<a id="store" class="quiet" href="https://apps.apple.com/app/id${store}">Get All the Timers</a>` : ''
  // The Play Store hands the referrer to the app when it first runs, so the timer is already there.
  const play = env.PLAY_STORE
    ? `<a id="play" class="quiet" hidden href="https://play.google.com/store/apps/details?id=${env.ANDROID_PACKAGE}&amp;referrer=${encodeURIComponent(`t=${code}`)}">Get All the Timers</a>` : ''
  // In a script, "<" could end it early.
  const data = found && JSON.stringify({ code, now: found.now, ...found.timer }).replace(/</g, '\\u003c')
  const body = found
    ? `<p class="from">${escape(found.from)} shared a timer</p><h1>${escape(found.timer.label || 'Timer')}</h1>
<p id="left" role="timer">&nbsp;</p><p id="note">&nbsp;</p>
<p id="other" class="from" hidden>To have it ring, open this link on a phone or tablet.</p>
<div id="app" hidden><a href="baderechtimers://t/${code}">Open in All the Timers</a>${get}${play}<p class="from">This page doesn’t ring. The app does.</p></div>
<script nonce="${nonce}">
let t = ${data}, skew = t.now - Date.now(), over = false
const $ = (id) => document.getElementById(id)
// An iPad says it is a Mac, but no Mac has a touch screen.
const apple = /iPhone|iPad/.test(navigator.userAgent) || (/Mac/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)
const android = /Android/.test(navigator.userAgent)
if ($('store')) $('store').hidden = android
if ($('play')) $('play').hidden = !android
const two = (n) => String(n).padStart(2, '0')
function draw() {
  const ms = t.endsAt === null ? t.left : t.endsAt - Date.now() - skew
  const s = Math.max(0, Math.ceil(ms / 1000)), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60
  $('left').textContent = over ? 'Over' : (h ? h + ':' + two(m) : m) + ':' + two(s % 60)
  $('note').textContent = over ? 'This timer was stopped.' : t.endsAt === null ? 'Paused' : ms <= 0 ? 'Time’s up'
    : 'Ends at ' + new Date(t.endsAt - skew).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
  $('app').hidden = over || ms <= 0 || !(apple || android)
  $('other').hidden = over || ms <= 0 || apple || android
}
async function ask() {
  if (document.hidden || over) return
  try {
    const res = await fetch('/v1/shared/' + t.code)
    if (res.status === 404) over = t.endsAt === null || t.endsAt > Date.now() + skew
    if (res.ok) { const n = await res.json(); skew = n.now - Date.now(); t = { code: t.code, ...n.timer } }
  } catch {}
  draw()
}
draw(); setInterval(draw, 250); setInterval(ask, 10000); document.addEventListener('visibilitychange', ask)
</script>`
    : '<h1>This timer is over</h1><p class="from">Ask for a new link if you need another one.</p>'
  return new Response(
    `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<meta name="robots" content="noindex"><title>${escape(title)}</title>${banner}
<meta property="og:title" content="${escape(title)}"><meta property="og:site_name" content="All the Timers">
<meta property="og:image" content="${env.PUBLIC_URL}/icon.png">
<style>:root{color-scheme:light dark}body{font:17px/1.5 system-ui;max-width:26rem;margin:14vh auto;padding:0 1.5rem;text-align:center}
h1{margin:.2rem 0;overflow-wrap:anywhere}p{margin:.4rem 0}.from{opacity:.65}
#left{font-size:5rem;font-weight:200;line-height:1.1;font-variant-numeric:tabular-nums}
a{display:block;margin:1rem auto;padding:.8rem 1.6rem;max-width:16rem;border-radius:99px;background:#ff9f0a;color:#000;font-weight:600;text-decoration:none}
a.quiet{background:#8883;color:inherit}#app,#other{margin-top:2.5rem}</style>
${body}</html>`,
    {
      status: found ? 200 : 404,
      headers: {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
        'referrer-policy': 'no-referrer',
        'content-security-policy':
          `default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'`,
      },
    },
  )
}
