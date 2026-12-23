/** Rounds of focus with a break after each, the last one long. Lengths are ms. The app has the same in `Pomodoro.swift`. */
export type Pomodoro = {
  focus: number
  short: number
  long: number
  rounds: number
  /** Even while focusing, odd on a break: 0 is the first focus, `rounds * 2 - 1` the long break. */
  step: number
}

export const isLast = (p: Pomodoro) => p.step === p.rounds * 2 - 1
export const nextOf = (p: Pomodoro): Pomodoro => ({ ...p, step: isLast(p) ? 0 : p.step + 1 })
export const lengthOf = (p: Pomodoro) => (p.step % 2 === 0 ? p.focus : isLast(p) ? p.long : p.short)

/** The timer's name, so whatever shows a timer shows the round. */
export function labelOf(p: Pomodoro): string {
  if (isLast(p)) return 'Long break'
  const name = p.step % 2 === 0 ? 'Focus' : 'Break'
  return p.rounds === 1 ? name : `${name}, ${Math.floor(p.step / 2) + 1} of ${p.rounds}`
}
