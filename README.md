# Timers

Shared, named timers for one household.

- `server/`: the Worker at `timers.baderech.app` (D1). Baderech sign-in, households, invites, devices. Timers come next.
  `pnpm test`, then `pnpm deploy:prod`.
- `app/`: the iPhone app, native SwiftUI. `gen.py` writes the Xcode project.

Sign-in needs the accounts Worker to list `baderechtimers://`, `https://timers.baderech.app` and
`com.beezyworks.timers`. That change is on the `timers-app` branch of BeezyWorksAccounts, based on `origin/main`.

Still to come: timers, quick access and the watch, Tavshil, the frame, and a portal linked from roburt for managing
timers from a Mac. A browser is never a device, so timers don't ring there. Before publishing: account deletion has to
reach this server too, as it does for Tavshil.

## The test app

`ios/` and `worker/` answer four questions on real phones. 3 and 4 passed on 2026-12-22 (iOS 27.3, phone locked): a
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
- Nothing rings on Shabbos or Yom Tov: a timer that would end then is refused. (Not in the test app.)

## Other apps

One server, on Cloudflare; no self-hosting for now. Tavshil will create, change and cancel timers as the signed-in
person; each is a normal timer they can push or share. When both apps are on a phone, only Timers rings.

## Layout

- `worker/`: test Cloudflare Worker `timers-test`, one Durable Object. `node smoke.mjs` checks the live rules.
- `ios/`: the test app. `App`, `PushService` (notification extension), `TimerActivity` (lock screen), `Shared`.
  `gen.py` writes the Xcode project. `simpush.sh` sends a simulated push (it does not start the extension).

## Setup

- `ios/Config/Secrets.xcconfig` (not in git) holds the Worker's host and key; see `Secrets.example.xcconfig`.
- Worker secrets: `TEST_KEY`, `APNS_KEY` (the `.p8` text), `APNS_KEY_ID`. The key is "Timers Push" (YVFK5LN64A), saved in `~/.appstoreconnect/`.

## Reading the results

Each phone reports to the Worker; the app's Log shows it. `dismissed · 4s after it ended` includes the time taken to
tap Stop. `extension:` or `app:` says which part of the app acted on a push. Leave the backup push off in test 2: it
could wake the phone and hide a late alarm.

Known simulator limits: iOS 27's never asks for alarm permission, and Stop is only reported if the build is signed
with a team certificate.
