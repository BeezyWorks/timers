import { HDate } from '@hebcal/core'
import SunCalc from 'suncalc'

/** Nothing may ring from `start` to `end` (epoch ms). */
export interface Quiet {
  start: number
  end: number
}
export interface Home {
  latitude: number
  longitude: number
  oneDayYomTov: boolean
}

const MINUTE = 60_000
const DAY = 86_400_000
/** Candle lighting is 18 minutes before sunset; stop 5 minutes sooner so nothing is left ringing as it comes in. */
const BEFORE_SUNSET = (18 + 5) * MINUTE
SunCalc.addTime(-8.5, 'ignored', 'tzeis')

/** Days are counted in UTC midnights and stand for the civil date, whatever the time zone. */
function isHoly(day: number, oneDay: boolean): boolean {
  const d = new Date(day)
  if (d.getUTCDay() === 6) return true
  const h = new HDate(new Date(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate()))
  const [month, date] = [h.getMonth(), h.getDate()]
  if (month === 1) return [15, 21].includes(date) || (!oneDay && [16, 22].includes(date))
  if (month === 3) return date === 6 || (!oneDay && date === 7)
  if (month === 7) return [1, 2, 10, 15, 22].includes(date) || (!oneDay && [16, 23].includes(date))
  return false
}

function sun(day: number, home: Home) {
  // Ask at local midday, since the answer is for the solar day nearest the instant.
  const t = SunCalc.getTimes(new Date(day + DAY / 2 - (home.longitude / 15) * 3_600_000), home.latitude, home.longitude)
  const sunset = t.sunset.getTime()
  const tzeis = (t as unknown as { tzeis: Date }).tzeis.getTime()
  // Far north in summer it never gets dark enough.
  return { sunset, tzeis: Number.isNaN(tzeis) ? sunset + 72 * MINUTE : tzeis }
}

/** Every Shabbos and Yom Tov touching the next `days` days. Back-to-back days are one stretch. */
export function quietTimes(home: Home, now: number, days = 45): Quiet[] {
  const first = Math.floor(now / DAY) * DAY - 3 * DAY
  const out: Quiet[] = []
  for (let day = first; day < now + days * DAY; day += DAY) {
    if (!isHoly(day, home.oneDayYomTov) || isHoly(day - DAY, home.oneDayYomTov)) continue
    let last = day
    while (isHoly(last + DAY, home.oneDayYomTov)) last += DAY
    const [start, end] = [sun(day - DAY, home).sunset - BEFORE_SUNSET, sun(last, home).tzeis]
    if (end > now && Number.isFinite(start)) out.push({ start, end })
  }
  return out
}
