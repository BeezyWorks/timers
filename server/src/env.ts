import type { ApnsEnv } from './apns'
import type { TimerBox } from './timerBox'

export interface Env extends ApnsEnv {
  DB: D1Database
  TIMERS: DurableObjectNamespace<TimerBox>
  AUTH?: Fetcher
  AUTH_URL: string
  PUBLIC_URL: string
  APPLE_APP_ID: string
}

/** An error whose message is safe to show the person. `code` is for the app. */
export class HttpError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message)
  }
}
