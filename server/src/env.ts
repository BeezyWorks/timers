import type { ApnsEnv } from './apns'
import type { FcmEnv } from './fcm'
import type { TimerBox } from './timerBox'

export interface Env extends ApnsEnv, FcmEnv {
  DB: D1Database
  TIMERS: DurableObjectNamespace<TimerBox>
  AUTH?: Fetcher
  AUTH_URL: string
  PUBLIC_URL: string
  APPLE_APP_ID: string
  /** The number in the app's App Store address. Unset until the app is released: Apple needs it to offer the App Clip. */
  APP_STORE_ID?: string
  /** The Android app's package name, and the SHA-256 fingerprints of the keys it is signed with, separated by commas. */
  ANDROID_PACKAGE: string
  ANDROID_CERTS?: string
  /** Set to anything once the app is in Google Play, so that pages offer it. */
  PLAY_STORE?: string
  /** Lets one screen at home read one person's timers, and nothing else. Both unset: no such screen. */
  BOARD_KEY?: string
  BOARD_USER?: string
  /** Requests from scripts and AI apps, per person, and wrong keys, per address. Unset in tests. */
  PERSON_LIMIT?: RateLimit
  GUESS_LIMIT?: RateLimit
}

/** An error whose message is safe to show the person. `code` is for the app. */
export class HttpError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message)
  }
}
