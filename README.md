# Timers

Shared, named timers for one household. Right now this repo holds only a **test app** that answers four questions on
real phones before the real app is designed:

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

## If this is published

- Anyone can host their own timer server, and other apps use it through a documented protocol. Baderech accounts sign in.
- Other apps (Tavshil first) create, change and cancel timers; each is a normal timer its owner can push or share.
- An app gets its own limited token for one server. Never send a Baderech session token to a server: whoever runs
  it could use the whole account.
- Only our Apple key can push to our iPhone app, so self-hosted servers need a small push relay that we run.

## Layout

- `worker/`: Cloudflare Worker `timers-test`, one Durable Object. `node smoke.mjs` checks the live rules.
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
