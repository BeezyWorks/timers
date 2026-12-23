import { type Pomodoro } from './pomodoro'

type Timer = {
  id: string; label: string; total: number; endsAt: number | null; left: number | null; source: string | null; pomodoro: Pomodoro | null
}

const seconds = (ms: number) => Math.max(0, Math.round(ms / 1000))

/** A timer as scripts, webhooks and AI apps see it. Part of the public API: add to it, but don't rename or remove. */
export function describe(t: Timer, now: number) {
  const p = t.pomodoro
  return {
    id: t.id,
    name: t.label,
    state: t.endsAt === null ? 'paused' : t.endsAt <= now ? 'ringing' : 'running',
    totalSeconds: seconds(t.total),
    secondsLeft: seconds(t.endsAt === null ? t.left! : t.endsAt - now),
    /** Null while paused. */
    endsAt: t.endsAt === null ? null : new Date(t.endsAt).toISOString(),
    /** The app, key or AI that made it; null if it was made in our own app. */
    source: t.source,
    pomodoro: p && {
      phase: p.step % 2 === 0 ? 'focus' : p.step === p.rounds * 2 - 1 ? 'long_break' : 'short_break',
      round: Math.floor(p.step / 2) + 1,
      rounds: p.rounds,
      /** The round is ready but nobody has started it. */
      waiting: t.endsAt === null && t.left === t.total,
    },
  }
}
