import { DurableObject } from 'cloudflare:workers'

import { push } from './apns'
import type { User } from './auth'
import { describe } from './describe'
import type { Env } from './env'
import { pushAndroid } from './fcm'
import { callHook, RETRIES, type HookEvent } from './hooks'
import { isLast, labelOf, lengthOf, nextOf, type Pomodoro } from './pomodoro'

const MINUTE = 60_000
/** A ring nobody answers is dropped after this. */
const RING_FOR = 60 * MINUTE
/** How far apart two people's clocks may be before "last" is taken literally. */
const CLOCK_SKEW = 2_000
/** Phones one timer can be shared with by link. */
const MOST_GUESTS = 50
const LONGEST = 7 * 24 * 60 * MINUTE

type Row = {
  id: string
  label: string
  owner: string
  shared: number
  total: number
  /** When it rings; null while paused. */
  endsAt: number | null
  /** What was left when it was paused. */
  left: number | null
  rang: number
  changedAt: number
  source: string | null
  /** A `Pomodoro` as JSON, if it is one. */
  pomodoro: string | null
  /** An address to call about this timer. */
  hook: string | null
}
/** A call to a webhook that hasn't been answered yet. `hookId` is null for a timer's own address. */
type Call = { id: string; userId: string; hookId: string | null; url: string; body: string; tries: number; nextAt: number }
const pomodoroOf = (t: Row): Pomodoro | null => (t.pomodoro ? JSON.parse(t.pomodoro) : null)
/** Someone the timer rings for. */
type Ear = { timerId: string; userId: string; dismissed: number }
/** Someone who asked to be asked, and hasn't answered yet. It doesn't ring for them. */
type Offer = { timerId: string; userId: string; fromUser: string }
/** A phone outside the household that opened the timer's link. It has no account, and it can't change the timer. */
type Guest = { timerId: string; id: string; token: string | null; clip: number; android: number }
type Phone = { id: string; userId: string; name: string; platform: string; token: string }

/** What a phone or web page can ask for. Times are epoch ms. `at` is when the person did it, which may be before now. */
export type Op =
  | { op: 'start'; id: string; at: number; label: string; total: number; endsAt: number; shared: boolean; people?: string[]; source?: string; pomodoro?: Pomodoro; hook?: string }
  /** Starts round `step` of a Pomodoro. */
  | { op: 'next'; id: string; at: number; step: number; endsAt: number }
  | { op: 'time'; id: string; at: number; total: number; endsAt?: number; left?: number }
  | { op: 'label'; id: string; label: string }
  | { op: 'share'; id: string; shared: boolean }
  | { op: 'push'; id: string; person: string }
  | { op: 'ring'; id: string; on: boolean }
  | { op: 'dismiss'; id: string; endsAt: number }
  | { op: 'cancel'; id: string }

/** Refusals come back as values: errors thrown across the object boundary lose their type. */
export type Refusal = { refused: string; message: string }
const refuse = (refused: string, message: string): Refusal => ({ refused, message })

export class TimerBox extends DurableObject<Env> {
  private sql = this.ctx.storage.sql

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env)
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS timers (id TEXT PRIMARY KEY, label TEXT NOT NULL, owner TEXT NOT NULL, shared INTEGER NOT NULL,
        total INTEGER NOT NULL, endsAt INTEGER, left INTEGER, rang INTEGER NOT NULL DEFAULT 0, changedAt INTEGER NOT NULL, source TEXT);
      CREATE TABLE IF NOT EXISTS ears (timerId TEXT NOT NULL, userId TEXT NOT NULL, dismissed INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (timerId, userId));
      CREATE TABLE IF NOT EXISTS offers (timerId TEXT NOT NULL, userId TEXT NOT NULL, fromUser TEXT NOT NULL, PRIMARY KEY (timerId, userId));
      CREATE TABLE IF NOT EXISTS receipts (code TEXT PRIMARY KEY, timerId TEXT NOT NULL, deviceId TEXT NOT NULL, userId TEXT NOT NULL,
        name TEXT NOT NULL, seq INTEGER NOT NULL, isSet INTEGER NOT NULL DEFAULT 0);
      CREATE TABLE IF NOT EXISTS guests (timerId TEXT NOT NULL, id TEXT NOT NULL, token TEXT, clip INTEGER NOT NULL, PRIMARY KEY (timerId, id));
      CREATE TABLE IF NOT EXISTS ended (id TEXT PRIMARY KEY, at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS calls (id TEXT PRIMARY KEY, userId TEXT NOT NULL, hookId TEXT, url TEXT NOT NULL, body TEXT NOT NULL,
        tries INTEGER NOT NULL DEFAULT 0, nextAt INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS counter (one INTEGER PRIMARY KEY CHECK (one = 1), seq INTEGER NOT NULL);
      INSERT OR IGNORE INTO counter VALUES (1, 0);
    `)
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('timers') WHERE name = 'pomodoro'").toArray().length)
      this.sql.exec('ALTER TABLE timers ADD COLUMN pomodoro TEXT')
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('timers') WHERE name = 'hook'").toArray().length)
      this.sql.exec('ALTER TABLE timers ADD COLUMN hook TEXT')
    if (!this.sql.exec("SELECT 1 FROM pragma_table_info('guests') WHERE name = 'android'").toArray().length)
      this.sql.exec('ALTER TABLE guests ADD COLUMN android INTEGER NOT NULL DEFAULT 0')
  }

  private timer = (id: string) => this.sql.exec<Row>('SELECT * FROM timers WHERE id = ?', id).toArray()[0] as Row | undefined
  private ears = (id: string) => this.sql.exec<Ear>('SELECT * FROM ears WHERE timerId = ?', id).toArray()
  private offers = (id: string) => this.sql.exec<Offer>('SELECT * FROM offers WHERE timerId = ?', id).toArray()
  private guests = (id: string) => this.sql.exec<Guest>('SELECT * FROM guests WHERE timerId = ?', id).toArray()
  private seq = () => this.sql.exec<{ seq: number }>('SELECT seq FROM counter').one().seq
  private bump = () => this.sql.exec<{ seq: number }>('UPDATE counter SET seq = seq + 1 RETURNING seq').one().seq

  private canSee = (t: Row, user: string) => Boolean(t.shared) || [...this.ears(t.id), ...this.offers(t.id)].some((e) => e.userId === user)

  /** Everything this person may see. `seq` rises with every change, so a phone can tell old news from new. */
  snapshot(user: string) {
    const now = Date.now()
    return {
      now,
      seq: this.seq(),
      timers: this.sql.exec<Row>('SELECT * FROM timers ORDER BY endsAt IS NULL, endsAt, id').toArray().flatMap((t) => {
        const ears = this.ears(t.id)
        const mine = ears.find((e) => e.userId === user)
        const offers = this.offers(t.id)
        const offer = offers.find((o) => o.userId === user)
        if (!t.shared && !mine && !offer) return []
        const phones = this.sql
          .exec<{ userId: string; name: string; isSet: number }>(
            'SELECT userId, name, MAX(isSet) AS isSet FROM receipts WHERE timerId = ? GROUP BY deviceId ORDER BY name', t.id)
          .toArray()
        return [{
          id: t.id, label: t.label, owner: t.owner, shared: Boolean(t.shared), total: t.total,
          endsAt: t.endsAt, left: t.left, source: t.source, pomodoro: pomodoroOf(t),
          rings: Boolean(mine && !mine.dismissed),
          /** Who wants to share it with me, until I answer. */
          offeredBy: offer?.fromUser ?? null,
          /** Everyone who hasn't answered yet. */
          asked: offers.map((o) => o.userId),
          /** How many phones outside the household have it, by its link. */
          guests: this.guests(t.id).length,
          people: ears.map((e) => ({
            id: e.userId, dismissed: Boolean(e.dismissed),
            phones: phones.filter((p) => p.userId === e.userId).map((p) => ({ name: p.name, isSet: Boolean(p.isSet) })),
          })),
        }]
      }),
    }
  }

  async act(user: User, fromDevice: string | null, op: Op): Promise<Refusal | { ok: true }> {
    const now = Date.now()
    if (op.op === 'start') {
      // A retry of one that arrived, even if it has ended since, must not start it again.
      const known = this.timer(op.id) || this.sql.exec('SELECT 1 FROM ended WHERE id = ?', op.id).toArray().length
      if (known) return { ok: true }
      // A Pomodoro goes on after a round ends, so one that reached a later round with no signal still counts.
      if (op.endsAt <= now && !op.pomodoro) return refuse('over', 'That timer already ended.')
      if (op.endsAt - now > LONGEST) return refuse('long', 'Timers can be up to a week long.')
      const people = await this.members(user.id, op.people ?? [])
      if (!people) return refuse('person', 'That person isn’t in your household.')
      this.sql.exec('INSERT INTO timers (id, label, owner, shared, total, endsAt, rang, changedAt, source, pomodoro, hook) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
        op.id, op.label, user.id, op.shared ? 1 : 0, op.total, op.endsAt, op.endsAt <= now ? 1 : 0, Math.min(op.at, now),
        op.source ?? null, op.pomodoro ? JSON.stringify(op.pomodoro) : null, op.hook ?? null)
      for (const p of new Set([user.id, ...people.ring])) this.sql.exec('INSERT INTO ears (timerId, userId) VALUES (?,?)', op.id, p)
      for (const p of people.ask) this.sql.exec('INSERT INTO offers VALUES (?,?,?)', op.id, p, user.id)
      this.report('started', this.timer(op.id)!, user)
      await this.changed(op.id, user, fromDevice, people.ring)
      this.offer(op.id, user, people.ask)
      return { ok: true }
    }

    const t = this.timer(op.id)
    // Already over: whatever was asked no longer matters.
    if (!t) return { ok: true }
    if (!this.canSee(t, user.id)) return refuse('missing', 'That timer is gone.')
    const mine = this.ears(t.id).find((e) => e.userId === user.id)

    switch (op.op) {
      case 'time': {
        // Phones may send changes late, so the last thing anyone did wins, not the last to arrive.
        const at = Math.min(op.at, now)
        if (at < t.changedAt - CLOCK_SKEW) return { ok: true }
        if (op.endsAt !== undefined) {
          if (op.endsAt <= now) return refuse('over', 'That timer already ended.')
          if (op.endsAt - now > LONGEST) return refuse('long', 'Timers can be up to a week long.')
        }
        this.sql.exec('UPDATE timers SET total = ?, endsAt = ?, left = ?, rang = 0, changedAt = ? WHERE id = ?',
          op.total, op.endsAt ?? null, op.endsAt === undefined ? op.left! : null, at, t.id)
        this.sql.exec('UPDATE ears SET dismissed = 0 WHERE timerId = ?', t.id)
        // A Pomodoro's next round waits at its full length, and letting it run is how some apps start it.
        this.report(t.pomodoro && t.left === t.total && op.endsAt !== undefined ? 'started' : 'changed', this.timer(t.id)!, user)
        break
      }
      case 'next': {
        const p = pomodoroOf(t)
        const at = Math.min(op.at, now)
        if (!p || op.step >= p.rounds * 2 || at < t.changedAt - CLOCK_SKEW) return { ok: true }
        if (op.endsAt - now > LONGEST) return refuse('long', 'Timers can be up to a week long.')
        // A round that came and went with no signal is not refused, since the ones after it are on their way.
        this.goTo(t, { ...p, step: op.step }, op.endsAt, at)
        this.report('started', this.timer(t.id)!, user)
        break
      }
      case 'label':
        this.sql.exec('UPDATE timers SET label = ? WHERE id = ?', op.label, t.id)
        this.report('changed', this.timer(t.id)!, user)
        break
      case 'share':
        if (t.owner !== user.id) return refuse('owner', 'Only the person who started it can change that.')
        this.sql.exec('UPDATE timers SET shared = ? WHERE id = ?', op.shared ? 1 : 0, t.id)
        this.bump()
        return { ok: true }
      case 'push': {
        const people = await this.members(user.id, [op.person])
        if (!people) return refuse('person', 'That person isn’t in your household.')
        // Reading the household let other requests in, so the timer may have ended.
        if (!this.timer(t.id)) return { ok: true }
        if (people.ask.length) {
          if (t.endsAt !== null && t.endsAt <= Date.now()) return refuse('over', 'That timer already ended.')
          const waiting = this.offers(t.id).some((o) => o.userId === op.person)
          if (waiting || this.ears(t.id).some((e) => e.userId === op.person && !e.dismissed)) return { ok: true }
          this.sql.exec('INSERT INTO offers VALUES (?,?,?)', t.id, op.person, user.id)
          this.bump()
          this.offer(t.id, user, people.ask)
          return { ok: true }
        }
        // They may have been asked before they stopped wanting to be.
        this.sql.exec('DELETE FROM offers WHERE timerId = ? AND userId = ?', t.id, op.person)
        this.sql.exec('INSERT INTO ears (timerId, userId) VALUES (?,?) ON CONFLICT DO UPDATE SET dismissed = 0', t.id, op.person)
        // Everyone, since the others' alarms now need a Stop all button.
        await this.changed(t.id, user, fromDevice, people.ring)
        return { ok: true }
      }
      case 'ring': {
        // Also the answer to an offer.
        const asked = this.offers(t.id).some((o) => o.userId === user.id)
        this.sql.exec('DELETE FROM offers WHERE timerId = ? AND userId = ?', t.id, user.id)
        if (op.on) this.sql.exec('INSERT OR IGNORE INTO ears (timerId, userId) VALUES (?,?)', t.id, user.id)
        else if (mine) {
          this.sql.exec('DELETE FROM ears WHERE timerId = ? AND userId = ?', t.id, user.id)
          // A private timer that rings for nobody would be invisible to everyone.
          if (!t.shared && !this.ears(t.id).length) return this.end(t, user, fromDevice, [user.id])
        } else if (asked) {
          // A no changes nobody else's alarm.
          await this.changed(t.id, user, fromDevice, [], [user.id])
          return { ok: true }
        }
        await this.changed(t.id, user, fromDevice, [], [...new Set([user.id, ...this.ears(t.id).map((e) => e.userId)])])
        return { ok: true }
      }
      case 'dismiss':
        // It must be this ring: someone may have added time since.
        if (!mine || t.endsAt === null || Math.abs(t.endsAt - op.endsAt) > 1000) return { ok: true }
        this.sql.exec('UPDATE ears SET dismissed = 1 WHERE timerId = ? AND userId = ?', t.id, user.id)
        if (this.ears(t.id).every((e) => e.dismissed)) {
          // The App Clip rings only when told to, so don't let a quick Stop here beat that.
          if (!t.rang) this.ctx.waitUntil(this.tellGuests(t, this.guests(t.id), 'ring', 'Time’s up'))
          if (await this.waitForNext(t, user, fromDevice)) return { ok: true }
          return this.end(t, user, fromDevice, [user.id], true)
        }
        await this.changed(t.id, user, fromDevice, [], [user.id])
        return { ok: true }
      case 'cancel':
        return this.end(t, user, fromDevice, this.ears(t.id).map((e) => e.userId))
    }
    await this.changed(t.id, user, fromDevice)
    return { ok: true }
  }

  /** A phone says it has set the alarm it was sent. The code is the only proof it needs, and only good for that. */
  receipt(code: string) {
    this.sql.exec('UPDATE receipts SET isSet = 1 WHERE code = ?', code)
  }

  /** One timer, as someone with its link may see it. */
  peek(id: string) {
    const t = this.timer(id)
    if (!t) return null
    return { now: Date.now(), seq: this.seq(), owner: t.owner, timer: { id: t.id, label: t.label, total: t.total, endsAt: t.endsAt, left: t.left } }
  }

  hasGuest(id: string, guest: string): boolean {
    return this.guests(id).some((g) => g.id === guest)
  }

  /** The App Clip and the app that replaces it use the same id, but not the same push token. */
  addGuest(id: string, guest: string, token: string | null, clip: boolean, android: boolean): 'ok' | 'over' | 'full' {
    if (!this.timer(id)) return 'over'
    const guests = this.guests(id)
    const known = guests.some((g) => g.id === guest)
    if (!known && guests.length >= MOST_GUESTS) return 'full'
    this.sql.exec(`INSERT INTO guests (timerId, id, token, clip, android) VALUES (?1, ?2, ?3, ?4, ?5) ON CONFLICT DO UPDATE
      SET token = CASE WHEN clip = ?4 THEN COALESCE(?3, token) ELSE ?3 END, clip = ?4, android = ?5`,
      id, guest, token, clip ? 1 : 0, android ? 1 : 0)
    if (!known) this.bump()
    return 'ok'
  }

  removeGuest(id: string, guest: string) {
    this.sql.exec('DELETE FROM guests WHERE timerId = ? AND id = ?', id, guest)
    if (this.timer(id)) this.bump()
  }

  /** Why this person can't change households yet, if there is a reason. */
  busy(user: string): boolean {
    return this.sql.exec('SELECT 1 FROM timers WHERE owner = ?', user).toArray().length > 0
  }

  /** Someone left: other people's timers stop ringing for them. */
  async removePerson(user: User) {
    const theirs = this.sql.exec<{ timerId: string }>('SELECT timerId FROM ears WHERE userId = ?1 UNION SELECT timerId FROM offers WHERE userId = ?1', user.id)
    for (const { timerId } of theirs.toArray()) {
      const t = this.timer(timerId)
      if (t) await this.act(user, null, { op: 'ring', id: t.id, on: false })
    }
  }

  /** Someone deleted their account: their own timers end for everyone. */
  async erasePerson(user: User) {
    // Nothing more is said about them, even to their own scripts.
    this.sql.exec('UPDATE timers SET hook = NULL WHERE owner = ?', user.id)
    this.sql.exec('DELETE FROM calls WHERE userId = ?', user.id)
    for (const t of this.sql.exec<Row>('SELECT * FROM timers WHERE owner = ?', user.id).toArray())
      await this.end(t, user, null, this.ears(t.id).map((e) => e.userId))
    await this.removePerson(user)
  }

  override async alarm() {
    const now = Date.now()
    for (const t of this.sql.exec<Row>('SELECT * FROM timers WHERE endsAt <= ?', now + 100).toArray()) {
      if (!t.rang) {
        this.sql.exec('UPDATE timers SET rang = 1 WHERE id = ?', t.id)
        this.report('rang', t, null)
        this.ctx.waitUntil(this.tell(t, this.ears(t.id).filter((e) => !e.dismissed).map((e) => e.userId), null, 'ring', 'Time’s up'))
        this.ctx.waitUntil(this.tellGuests(t, this.guests(t.id), 'ring', 'Time’s up'))
        const late = this.offers(t.id).map((o) => o.userId)
        if (late.length) {
          this.sql.exec('DELETE FROM offers WHERE timerId = ?', t.id)
          this.bump()
          this.ctx.waitUntil(this.tell(t, late, null, 'off', 'It ended before you answered'))
        }
      } else if (t.endsAt! + RING_FOR <= now) {
        if (!(await this.waitForNext(t, null, null))) await this.end(t, null, null, this.ears(t.id).map((e) => e.userId))
      }
    }
    for (const c of this.sql.exec<Call>('SELECT * FROM calls WHERE nextAt <= ?', now + 100).toArray()) this.ctx.waitUntil(this.call(c))
    this.sql.exec('DELETE FROM ended WHERE at <= ?', now - 24 * 60 * MINUTE)
    this.sql.exec('DELETE FROM guests WHERE timerId NOT IN (SELECT id FROM timers UNION SELECT id FROM ended)')
    await this.schedule()
  }

  private async schedule() {
    const { at: next } = this.sql
      .exec<{ at: number | null }>(`SELECT MIN(CASE WHEN rang THEN endsAt + ${RING_FOR} ELSE endsAt END) AS at FROM timers WHERE endsAt IS NOT NULL`)
      .one()
    // Guests outlive a timer that rang by a day. Without another timer nothing else would clear them away.
    const { at: clear } = this.sql
      .exec<{ at: number | null }>(`SELECT MIN(at) + ${24 * 60 * MINUTE} AS at FROM ended WHERE id IN (SELECT timerId FROM guests)`)
      .one()
    const { at: retry } = this.sql.exec<{ at: number | null }>('SELECT MIN(nextAt) AS at FROM calls').one()
    const times = [next, clear, retry].filter((at) => at !== null)
    if (times.length) await this.ctx.storage.setAlarm(Math.min(...times))
    else await this.ctx.storage.deleteAlarm()
  }

  /** Calls the timer's own webhook, and those of everyone it rings for. `t` is the timer as the event is about it. */
  private report(event: HookEvent, t: Row, by: User | null) {
    const now = Date.now()
    const people = [...new Set([t.owner, ...this.ears(t.id).map((e) => e.userId)])]
    const timer = describe({ ...t, pomodoro: pomodoroOf(t) }, now)
    const ended = event === 'stopped' || event === 'cancelled'
    const body = JSON.stringify({
      event, at: new Date(now).toISOString(), by: by?.name ?? null,
      timer: { ...timer, state: ended ? 'over' : event === 'rang' ? 'ringing' : timer.state, ...(ended || event === 'rang' ? { secondsLeft: 0 } : {}) },
    })
    this.ctx.waitUntil((async () => {
      const { results } = await this.env.DB.prepare(`SELECT id AS hookId, user_id AS userId, url FROM hooks WHERE user_id IN (${people.map(() => '?').join(',')})`)
        .bind(...people).all<{ hookId: string | null; userId: string; url: string }>()
      if (t.hook) results.push({ hookId: null, userId: t.owner, url: t.hook })
      await Promise.all(results.map((r) => {
        const c: Call = { ...r, id: crypto.randomUUID(), body, tries: 0, nextAt: now }
        this.sql.exec('INSERT INTO calls (id, userId, hookId, url, body, nextAt) VALUES (?,?,?,?,?,?)', c.id, c.userId, c.hookId, c.url, c.body, c.nextAt)
        return this.call(c)
      }))
    })())
  }

  /** What to say when a timer is ended. Someone can stop a ring before this object has woken up to say that it rang. */
  private reportEnd(t: Row, by: User | null) {
    const rang = t.rang || (t.endsAt !== null && t.endsAt <= Date.now() + CLOCK_SKEW)
    if (rang && !t.rang) this.report('rang', t, null)
    this.report(rang ? 'stopped' : 'cancelled', t, by)
  }

  /** One try. If this object is shut down halfway, the alarm tries again. */
  private async call(c: Call) {
    this.sql.exec('UPDATE calls SET nextAt = ? WHERE id = ?', Date.now() + 30_000, c.id)
    await this.schedule()
    const status = await callHook(this.env, c.userId, c.url, c.id, c.body)
    const answered = c.hookId === null || (await this.env.DB.prepare('UPDATE hooks SET last_at = ?, last_status = ? WHERE id = ?')
      .bind(Date.now(), status, c.hookId).run()).meta.changes > 0
    // Taken as heard, told never to call again, the person deleted the webhook, or it's time to give up.
    if ((status >= 200 && status < 300) || status === 410 || !answered || c.tries >= RETRIES.length) this.sql.exec('DELETE FROM calls WHERE id = ?', c.id)
    else this.sql.exec('UPDATE calls SET tries = tries + 1, nextAt = ? WHERE id = ?', Date.now() + RETRIES[c.tries], c.id)
    await this.schedule()
  }

  /** The given people, by whether it may just ring for them or they want to be asked. Null if one isn't in the caller's household. */
  private async members(user: string, ids: string[]): Promise<{ ring: string[]; ask: string[] } | null> {
    const others = [...new Set(ids)].filter((id) => id !== user)
    if (!others.length) return { ring: [], ask: [] }
    const { results } = await this.env.DB.prepare(
      `SELECT m.user_id AS id, json_extract(s.data, '$.askFirst') AS asks FROM members m LEFT JOIN settings s ON s.user_id = m.user_id
       WHERE m.household_id = (SELECT household_id FROM members WHERE user_id = ?)`,
    ).bind(user).all<{ id: string; asks: number | null }>()
    if (!others.every((id) => results.some((r) => r.id === id))) return null
    const asks = (id: string) => Boolean(results.find((r) => r.id === id)!.asks)
    return { ring: others.filter((id) => !asks(id)), ask: others.filter(asks) }
  }

  /** Puts a Pomodoro at a round, running until `endsAt` or, with null, ready to start. */
  private goTo(t: Row, p: Pomodoro, endsAt: number | null, at: number) {
    this.sql.exec('UPDATE timers SET pomodoro = ?, label = ?, total = ?, endsAt = ?, left = ?, rang = ?, changedAt = ? WHERE id = ?',
      JSON.stringify(p), labelOf(p), lengthOf(p), endsAt, endsAt === null ? lengthOf(p) : null, endsAt !== null && endsAt <= Date.now() ? 1 : 0, at, t.id)
    this.sql.exec('UPDATE ears SET dismissed = 0 WHERE timerId = ?', t.id)
  }

  /** A Pomodoro's ring was stopped, or nobody answered it: the next round waits to be started. False if there is none. */
  private async waitForNext(t: Row, by: User | null, fromDevice: string | null): Promise<boolean> {
    const p = pomodoroOf(t)
    if (!p || isLast(p)) return false
    this.reportEnd(t, by)
    this.goTo(t, nextOf(p), null, Date.now())
    // Only these people, because a guest's phone may go on ringing.
    await this.changed(t.id, by, fromDevice, [], this.ears(t.id).map((e) => e.userId))
    return true
  }

  /** `stillRings`: everyone here stopped their own ring, which doesn't stop a guest's. */
  private async end(t: Row, by: User | null, fromDevice: string | null, tell: string[], stillRings = false): Promise<{ ok: true }> {
    this.reportEnd(t, by)
    const guests = stillRings ? [] : this.guests(t.id)
    if (!stillRings) this.sql.exec('DELETE FROM guests WHERE timerId = ?', t.id)
    // Their question goes away too.
    tell = [...new Set([...tell, ...this.offers(t.id).map((o) => o.userId)])]
    this.sql.exec('DELETE FROM timers WHERE id = ?', t.id)
    this.sql.exec('DELETE FROM offers WHERE timerId = ?', t.id)
    this.sql.exec('DELETE FROM ears WHERE timerId = ?', t.id)
    this.sql.exec('DELETE FROM receipts WHERE timerId = ?', t.id)
    this.sql.exec('INSERT OR REPLACE INTO ended VALUES (?, ?)', t.id, Date.now())
    this.bump()
    await this.schedule()
    const [gone, why] = [{ ...t, endsAt: null, left: null }, by ? `Stopped by ${by.name}` : 'Stopped']
    this.ctx.waitUntil(Promise.all([this.tell(gone, tell, fromDevice, 'off', why), this.tellGuests(gone, guests, 'off', why)]))
    return { ok: true }
  }

  private offer(id: string, by: User, people: string[]) {
    this.ctx.waitUntil(this.tell(this.timer(id)!, people, null, 'offer', `${by.name} would like to share this timer with you`))
  }

  /** `loud` people are being handed the timer. `only` limits who is told; otherwise everyone it rings for. */
  private async changed(id: string, by: User | null, fromDevice: string | null, loud: string[] = [], only?: string[]) {
    this.bump()
    await this.schedule()
    const t = this.timer(id)!
    const ears = this.ears(id)
    const time = span(t.endsAt === null ? t.left! : t.endsAt - Date.now())
    const status = t.pomodoro && t.left === t.total ? `Ready to start, ${time}` : t.endsAt === null ? `Paused with ${time} left` : `${time} left`
    const who = only ?? ears.map((e) => e.userId)
    const on = who.filter((u) => ears.some((e) => e.userId === u && !e.dismissed))
    this.ctx.waitUntil(Promise.all([
      this.tell(t, on.filter((u) => loud.includes(u)), fromDevice, 'handed', `From ${by?.name}: ${status}`),
      this.tell(t, on.filter((u) => !loud.includes(u)), fromDevice, 'on', status),
      this.tell(t, who.filter((u) => !on.includes(u)), fromDevice, 'off', 'Won’t ring here'),
      // Who else it rings for is nothing to a guest.
      ...(only || loud.length ? [] : [this.tellGuests(t, this.guests(id), 'on', status)]),
    ]))
  }

  /** The same pushes for phones outside the household. They learn nothing about who else has the timer. */
  private async tellGuests(t: Row, guests: Guest[], kind: 'on' | 'off' | 'ring', body: string) {
    const seq = this.seq()
    await Promise.all(guests.map(async (g) => {
      if (!g.token) return
      const expires = (kind === 'off' ? Date.now() : (t.endsAt ?? Date.now() + 24 * 60 * MINUTE)) + RING_FOR
      const timer = { id: t.id, label: t.label, kind, endsAt: t.endsAt, left: t.left, total: t.total, seq, user: 'guest', others: false }
      const title = t.label || 'Timer'
      const result = g.android ? await pushAndroid(this.env, g.token, { title, body, timer: JSON.stringify(timer) }, { expires }) : await push(this.env, g.token, {
        aps: {
          alert: { title, body },
          'mutable-content': 1,
          'content-available': 1,
          'thread-id': 'timers',
          ...(kind === 'ring' ? { sound: 'default', 'interruption-level': 'time-sensitive' } : { 'interruption-level': 'passive' }),
        },
        timer,
      }, { collapse: t.id, expires, clip: Boolean(g.clip) })
      if (result === 'gone') this.sql.exec('UPDATE guests SET token = NULL WHERE timerId = ? AND id = ? AND token = ?', t.id, g.id, g.token)
    }))
  }

  /**
   * Pushes a timer's state to people's phones. Always a visible push, because that is what runs our extension when the
   * app is closed; the quiet ones make no sound and don't light the screen.
   */
  private async tell(t: Row, people: string[], except: string | null, kind: 'on' | 'handed' | 'off' | 'ring' | 'offer', body: string) {
    if (!people.length) return
    // Taken before any waiting, so a slow push still carries the number of the change it is about.
    const seq = this.seq()
    const ringing = this.ears(t.id).filter((e) => !e.dismissed)
    const { results } = await this.env.DB.prepare(
      `SELECT id, user_id AS userId, name, platform, push_token AS token FROM devices
       WHERE push_token IS NOT NULL AND user_id IN (${people.map(() => '?').join(',')})`,
    ).bind(...people).all<Phone>()
    await Promise.all(results.filter((d) => d.id !== except).map(async (d) => {
      const forget = () => this.env.DB.prepare('UPDATE devices SET push_token = NULL WHERE id = ? AND push_token = ?').bind(d.id, d.token).run()
      if (d.platform === 'watchos' || d.platform === 'wearos') {
        // Only tells the watch face to fetch the timers again. An offer or an ending changes nothing there.
        if (kind === 'ring' || kind === 'offer') return
        const opts = { collapse: 'timers', expires: Date.now() + RING_FOR }
        const result = d.platform === 'wearos' ? await pushAndroid(this.env, d.token, { fetch: 'timers' }, opts)
          : await push(this.env, d.token, { aps: { 'content-changed': true } }, { ...opts, watchFace: true })
        if (result === 'gone') await forget()
        return
      }
      let receipt: string | undefined
      if ((kind === 'on' || kind === 'handed') && this.timer(t.id)) {
        receipt = `${this.ctx.id.toString()}.${crypto.randomUUID()}`
        this.sql.exec('DELETE FROM receipts WHERE timerId = ? AND deviceId = ? AND seq < ?', t.id, d.id, seq)
        this.sql.exec('INSERT INTO receipts (code, timerId, deviceId, userId, name, seq) VALUES (?,?,?,?,?,?)',
          receipt, t.id, d.id, d.userId, d.name, seq)
      }
      const loud = kind === 'handed' || kind === 'ring' || kind === 'offer'
      const title = t.label || (kind === 'offer' ? `${span(t.total)} timer` : 'Timer')
      // A late "set" is no use after the ring; a late "stop" still is, for as long as something could be ringing.
      const expires = (kind === 'off' ? Date.now() : (t.endsAt ?? Date.now() + 24 * 60 * MINUTE)) + RING_FOR
      // Not a `timer` if it is an offer, which an app from before offers would set an alarm for.
      const about = kind === 'offer' ? { offer: { id: t.id, user: d.userId } } : {
        timer: { id: t.id, label: t.label, kind, endsAt: t.endsAt, left: t.left, total: t.total, seq, receipt, user: d.userId,
          ...(t.pomodoro ? { pomodoro: pomodoroOf(t) } : {}),
          others: ringing.some((e) => e.userId !== d.userId) },
      }
      if (d.platform === 'android') {
        const [[key, value]] = Object.entries(about)
        if ((await pushAndroid(this.env, d.token, { title, body, [key]: JSON.stringify(value) }, { expires })) === 'gone') await forget()
        return
      }
      const result = await push(this.env, d.token, {
        aps: {
          alert: { title, body },
          ...(kind === 'offer' ? { category: 'offer' } : {}),
          'mutable-content': 1,
          'content-available': 1,
          'thread-id': 'timers',
          ...(loud ? { sound: 'default', 'interruption-level': 'time-sensitive' } : { 'interruption-level': 'passive' }),
        },
        ...about,
      }, { collapse: t.id, expires })
      if (result === 'gone') await forget()
    }))
  }
}

function span(ms: number): string {
  const s = Math.max(0, Math.round(ms / 1000))
  const [h, m] = [Math.floor(s / 3600), Math.floor((s % 3600) / 60)]
  if (h) return m ? `${h} hr ${m} min` : `${h} hr`
  return m ? (s % 60 ? `${m}:${String(s % 60).padStart(2, '0')}` : `${m} min`) : `${s} sec`
}
