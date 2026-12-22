import { expect, it } from 'vitest'
import { quietTimes } from '../src/quiet'

const jerusalem = { latitude: 31.78, longitude: 35.22, oneDayYomTov: true }
const chicago = { latitude: 41.88, longitude: -87.63, oneDayYomTov: false }
const at = (s: string) => Date.parse(s)
const near = (a: number, s: string, minutes = 4) => expect(Math.abs(a - at(s)) / 60_000, new Date(a).toISOString()).toBeLessThan(minutes)

it('covers Shabbos from before candle lighting to tzeis', () => {
  // Chicago, Friday 25 December 2026: sunset 4:24 pm.
  const [shabbos] = quietTimes(chicago, at('2026-12-22T18:00:00Z'))
  near(shabbos.start, '2026-12-25T16:01:00-06:00')
  expect(shabbos.end).toBeGreaterThan(at('2026-12-26T17:05:00-06:00'))
  expect(shabbos.end).toBeLessThan(at('2026-12-26T17:20:00-06:00'))
})

it('keeps one day of Yom Tov or two', () => {
  // Shavuos 5787 is Friday 11 June 2027, so it runs into Shabbos either way.
  const days = (home: typeof chicago, from: string) => quietTimes(home, at(from), 6).map((q) => (q.end - q.start) / 86_400_000)
  expect(days(jerusalem, '2027-06-08T12:00:00Z')[0]).toBeGreaterThan(2)
  // Pesach 5787 starts Thursday 22 April 2027: one day, then Shabbos is separate only in name.
  // Sukkos 5788 starts Saturday 16 October 2027: Israel stops after Shabbos, elsewhere Sunday too.
  expect(days(jerusalem, '2027-10-13T12:00:00Z')[0]).toBeLessThan(1.2)
  expect(days(chicago, '2027-10-13T12:00:00Z')[0]).toBeGreaterThan(2)
})

it('is quiet right now if asked during Shabbos', () => {
  const now = at('2026-12-26T12:00:00-06:00')
  const [q] = quietTimes(chicago, now)
  expect(q.start < now && q.end > now).toBe(true)
})
