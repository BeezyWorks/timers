# Hour House

In the App Store it is "Hour House: Shared Timers", because another developer account holds the plain name. Everywhere else
it is "Hour House". Siri also takes "Our House", which sounds the same (`INAlternativeAppNames` in `app/Config/Info.plist`).

Shared, named timers for one household. They ring as real alarms on iPhone, iPad and
Android, through silent and Focus.

- `server/`: the Worker at `timers.baderech.app`. People, households and devices are in D1; each household's timers are
  in one Durable Object, which also sends the pushes. `pnpm test`, then `pnpm deploy:prod`.
- `app/`: the native SwiftUI app. `gen.py` writes the Xcode project. Launch with `-demo` for made-up timers.
- `android/`: the native Android and Wear OS apps, in Kotlin and Compose. See [Android](#android).
- `web/`: the portal. A browser is never a device, so nothing rings there.

How a timer stays right everywhere: a phone sets its own alarm first and tells the server after, so it works with no
signal. The server pushes the change to the other phones, where `PushService` sets the alarm even if the app is closed.
Every change has a number, and each phone ignores news older than what it has (`app/Shared/AlarmBook.swift`). At the end
time the server also pushes "time's up", in case an alarm is late.

Sign-in uses Baderech accounts: the accounts Worker must list `baderechtimers://`, `https://timers.baderech.app` and
`com.beezyworks.timers`.

The watch app (`app/Watch`, complication in `app/WatchWidget`) asks the phone to make every change. The phone ignores
requests older than ten seconds.

A timer started on the watch rings on the watch (`WristAlarm.swift`), and on the phone a minute later unless it was stopped:

- The phone sets its alarm for the end time first. Only after watchOS has taken the watch's alarm does the watch tell the
  phone to hold back, so if anything fails the phone rings on time.
- Ten seconds before the end the watch checks it is being worn, and if not the phone rings on time. This needs a passcode
  on the watch.
- Stop on the watch goes to the phone and to the server at once; either one silences the phone.
- watchOS allows an app one alarm, set while the app is open. With several timers from the watch, it rings the next one and
  the phone rings the others on time, until the watch app is opened again.

The complication hears of a change in three ways, since watchOS may hold any of them back: the server pushes to it (WidgetKit
push) and it fetches the timers itself; the same change's push wakes the phone app, which sends the watch the timers; and
it asks the server every half hour. While the watch app is open it asks the phone every ten seconds, or the server if the
phone doesn't answer.

## Siri

`app/Timers/SiriTimer.swift`. On iOS 27 "set a 1 hour timer for the chicken" reaches `CreateTimerIntent`, if Siri picks this
app over Clock. Apple's request holds only a length and a label, so `SiriWords.swift` looks for "household" (everyone sees it,
only mine rings) and "for everyone" (it rings for everyone) in the label and takes them out. Whether Siri leaves those words
there is up to Siri. "Start a household timer in Hour House" and "Start a timer for everyone in Hour House" don't
depend on that: Siri asks for the length and the name.

## Android

`android/app` is the phone and tablet app, `android/wear` the watch app and complication, and `android/shared` what both
use: the timer rules (`Alarms.kt`, with tests), the alarm sound, and what phone and watch say to each other.

    cd android && ./gradlew :shared:testDebugUnitTest :app:lintDebug :wear:lintDebug :app:assembleDebug :wear:assembleDebug

It works as the iOS app does, with these differences:

- `AlarmBook.kt` sets alarm-clock alarms, and `RingService` rings. Android forgets alarms when a phone restarts, so they are
  set again before the first unlock. That is why the alarms are kept in device-protected storage and the sign-in is not.
- Pushes are data only (`server/src/fcm.ts`), and the app sets the alarm itself (`Push.kt`).
- Each timer started on the watch has its own alarm there. The watch also buzzes along with whatever the phone is ringing.
  Wear OS has no full-screen alarms for apps, so a ring is a notification with Stop, shown over the watch face.
- Voice timers come through Android's `SET_TIMER`, if the person picks this app for timers.
- In place of the App Clip, the link's page opens Google Play, which hands the link to the app at its first launch.

Debug builds show made-up timers with `adb shell am start -n com.beezyworks.timers/.MainActivity --es demo ringing` (see
`Demo.kt`), and `DebugReceiver.kt` stands in for pushes, a watch or a phone, and can point the app at a local Worker.

Not in git, and needed for a release:

1. A Firebase project with an app `com.beezyworks.timers`: `google-services.json` in both `android/app` and `android/wear`.
   Without it the apps build and ring, but get no pushes. Its service account key is the Worker secret `FCM_SERVICE_ACCOUNT`.
2. A signing key, in `android/signing.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`). Phone and watch
   need the same one. Its SHA-256 fingerprint, and Google Play's, go in `ANDROID_CERTS` so links open the app.
3. `PLAY_STORE` set to `"1"` in `server/wrangler.jsonc` once the app is in Google Play.

`./gradlew -Pversion=X.Y.Z bundleRelease` makes both bundles. The release workflow doesn't build Android yet.

## Pomodoro

A Pomodoro is one timer that goes from round to round (`app/Shared/Pomodoro.swift`, `server/src/pomodoro.ts`). Its label is
the round, like "Focus, 2 of 4", so the watch, the web page and older apps show it without knowing what it is.

- A round never starts by itself. `next` starts one, at the end of the last or before it.
- Stopping the ring (`dismiss`), or an hour of nobody answering, leaves the next round paused at its full length. After the
  long break it ends the timer instead.
- `next` may be about a round that is already over, unlike a normal start, so rounds done with no signal catch up in order.

The server has to be deployed before an app that starts them is released: an older one drops the rounds.

## Sharing one timer by link

`timers.baderech.app/t/CODE` gives one timer to anyone who opens it, with no account, until the timer ends. The phone
that opens it is a guest: it rings there and follows every change, but only the household can make changes. A guest is a
random id and a push token, kept with the timer (`guests` in `timerBox.ts`). The owner stopping their own ring leaves
the guests' ringing.

- With the app, the link opens it and asks first (`OpenedLinkView`).
- Without it, the link opens the App Clip (`app/Clip`), which shows the countdown. A clip can't run a push extension, so
  it couldn't move an alarm when the timer changes. The server tells it when to ring instead, as a notification.
- Once the app is installed it finds the clip's links in the app group and has the timer going at first launch.
- Anywhere else, the link is a web page that counts down.

Builds leave the App Clip out for now, because its id isn't registered with Apple. To put it back: at developer.apple.com,
Identifiers, add an App ID of type App Clip, `com.beezyworks.timers.Clip`, with `com.beezyworks.timers` as its parent and the
capabilities in `app/Config/Clip.entitlements`, then take out the `rm -rf "$app/AppClips"` line in `scripts/build-local.sh`.

The App Clip opens from links only once the app is in the App Store. On release:

1. In App Store Connect, fill in the default App Clip experience, and add an advanced one for `https://timers.baderech.app/t`.
2. Set `APP_STORE_ID` in `server/wrangler.jsonc` to the app's number and deploy. That turns on the page's App Store
   button and App Clip banner.

Before that, TestFlight testers can start the clip from the TestFlight app (App Store Connect, the build's App Clip section,
up to three links), or on a phone with Settings > Developer > Local Experiences, for `https://timers.baderech.app/t` and
`com.beezyworks.timers.Clip`. `simctl launch` with `SIMCTL_CHILD__XCAppClipURL` set runs it in the simulator, and in debug
builds `-server http://localhost:8787` points links at a local Worker.

## AI apps, scripts and webhooks

`web/developers.html` (`/developers`) is the public documentation. What it promises has to keep working.

- `/mcp` (`mcp.ts`) is for AI apps. People sign in through the accounts Worker, which must list
  `https://timers.baderech.app/mcp` with the scope `timers:write`; its `MCP_REDIRECT_URIS` decides which AI apps can.
- `/api` (`api.ts`) is for people's own scripts, with keys they make on the web page. A key works nowhere else, and can't
  make keys or webhooks.
- Both go through `control.ts`, which turns "add five minutes" into the same `Op` a phone sends.
- Webhooks (`hooks.ts`) are called by the household's Durable Object, which keeps each call until it is answered or has
  failed five times. `rang` and `stopped` are separate events.

Still to come: a timer that starts another by itself (phones must know of it in advance, to ring with no signal), and
sign-in for other companies' apps.

## Releases

A push to `main` with a `feat` or `fix` commit makes a release (`.github/workflows/release.yml`): the server's tests run,
the version is tagged, and the Mac mini builds that tag and uploads it to TestFlight. Builds queue behind the other apps'
and show up in Ship Watch and as `ship/ios` statuses on the commit. By hand, on the mini: `scripts/ship-gui.sh vX.Y.Z`.
The Worker and the web page are not part of this; `pnpm deploy:prod` in `server/` deploys them.

Still to come: Control Center, iPhone widgets, and the frame. Deleting an account here erases what this server
keeps. Deleting it from another Baderech app doesn't reach this server yet: the accounts Worker only tells Tavshil.

App Store links: `https://timers.baderech.app/privacy` for the policy and `/about` for support (`web/*.html`).

## The test app

`ios/` and `worker/` answer four questions on real phones. 1 passed on 2027-01-01, with the released app: Siri used it with
and without the app's name in the request. 3 and 4 passed on 2026-12-22 (iOS 27.3, phone locked): a
push set the alarm in about a second, and another stopped it while it rang.

1. Does "Hey Siri, set a 5 minute timer" reach this app instead of Clock?
2. Does a locked phone ring on time, over 20 timers?
3. Can a push set an alarm on another phone while the app is closed?
4. Can a push stop an alarm that is already ringing there?

## Rules decided so far

- A timer is one shared thing: pausing, adding time or cancelling changes it for everyone.
- Dismissing a ring silences all of that person's devices. Other subscribers keep ringing.
- Handing a timer to someone does not unsubscribe you.
- New timers are private by default; the default can be changed.
- Anyone can choose to be asked first. A timer pushed to them is then an offer: it rings only after they accept.

## Other apps

One server, on Cloudflare; no self-hosting for now. Tavshil creates, changes and cancels timers as the signed-in
person; each is a normal timer they can push or share. When both apps are on a phone, only Hour House rings.

Tavshil's Worker calls `TavshilTimers` (`server/src/tavshil.ts`) over a service binding, which nothing else can reach.
It sees only timers made in Tavshil, and only for people with this app on a phone. Its binding names that class, so
deploy this Worker first. Tavshil goes quiet on a phone once this app there says it has set the alarm.

## Layout

- `worker/`: test Cloudflare Worker `timers-test`, one Durable Object. `node smoke.mjs` checks the live rules.
- `ios/`: the test app. `App`, `PushService` (notification extension), `TimerActivity` (lock screen), `Shared`.
  `gen.py` writes the Xcode project. `simpush.sh` sends a simulated push (it does not start the extension).

## Setup

- `ios/Config/Secrets.xcconfig` (not in git) holds the Worker's host and key; see `Secrets.example.xcconfig`.
- Worker secrets: `TEST_KEY`, `APNS_KEY` (the `.p8` text), `APNS_KEY_ID`.

## Reading the results

Each phone reports to the Worker; the app's Log shows it. `dismissed · 4s after it ended` includes the time taken to
tap Stop. `extension:` or `app:` says which part of the app acted on a push. Leave the backup push off in test 2: it
could wake the phone and hide a late alarm.

Known simulator limits: iOS 27's never asks for alarm permission, and Stop is only reported if the build is signed
with a team certificate.
