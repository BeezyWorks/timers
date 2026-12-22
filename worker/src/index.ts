import { DurableObject } from 'cloudflare:workers'

import { push, type ApnsEnv } from './apns'

interface Env extends ApnsEnv {
  HOUSEHOLD: DurableObjectNamespace<Household>
  TEST_KEY: string
}

type Device = { id: string; person: string; name: string; token: string | null }
type Timer = { id: string; label: string; endsAt: number; createdBy: string; backup: number; state: string }

class BadRequest extends Error {}
const str = (v: unknown, name: string, max = 200): string => {
  if (typeof v !== 'string' || !v || v.length > max) throw new BadRequest(`${name} is missing or too long`)
  return v
}

/** The one test household: its devices, timers and a log of what each phone reports. */
export class Household extends DurableObject<Env> {
  private sql = this.ctx.storage.sql

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env)
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS devices (id TEXT PRIMARY KEY, person TEXT NOT NULL, name TEXT NOT NULL, token TEXT);
      CREATE TABLE IF NOT EXISTS timers (id TEXT PRIMARY KEY, label TEXT NOT NULL, endsAt REAL NOT NULL,
        createdBy TEXT NOT NULL, backup INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL DEFAULT 'running');
      CREATE TABLE IF NOT EXISTS targets (timerId TEXT, deviceId TEXT, PRIMARY KEY (timerId, deviceId));
      CREATE TABLE IF NOT EXISTS events (n INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, timerId TEXT,
        deviceId TEXT, kind TEXT NOT NULL, detail TEXT);
    `)
  }

  private log(kind: string, timerId: string | null, deviceId: string | null, detail = '', at = Date.now()) {
    this.sql.exec('INSERT INTO events (at, timerId, deviceId, kind, detail) VALUES (?,?,?,?,?)', at, timerId, deviceId, kind, detail.slice(0, 500))
  }

  private timer(id: string) {
    return this.sql.exec<Timer>('SELECT * FROM timers WHERE id = ?', id).toArray()[0]
  }

  /** The devices that hold this timer. */
  private holders(timerId: string) {
    return this.sql
      .exec<Device>('SELECT d.* FROM devices d JOIN targets t ON t.deviceId = d.id WHERE t.timerId = ?', timerId)
      .toArray()
  }

  private async send(devices: Device[], action: 'set' | 'stop' | 'ring', t: Timer) {
    await Promise.all(
      devices.map(async (d) => {
        const body = { set: 'Timer set', stop: 'Timer stopped', ring: 'Time is up' }[action]
        const result = d.token
          ? await push(this.env, d.token, {
              // The alert runs the notification extension; content-available may also wake the app itself.
              aps: {
                alert: { title: t.label, body },
                'mutable-content': 1,
                'content-available': 1,
                ...(action === 'ring' ? { sound: 'default', 'interruption-level': 'time-sensitive' } : {}),
              },
              timer: { action, id: t.id, label: t.label, endsAt: t.endsAt, deviceId: d.id },
            })
          : 'this phone has no push token'
        this.log(`push-${action}`, t.id, d.id, result)
      }),
    )
  }

  private async schedule() {
    const next = this.sql
      .exec<{ at: number | null }>("SELECT MIN(endsAt) AS at FROM timers WHERE backup = 1 AND state = 'running'")
      .one().at
    if (next === null) await this.ctx.storage.deleteAlarm()
    else await this.ctx.storage.setAlarm(next)
  }

  override async alarm() {
    const due = this.sql
      .exec<Timer>("SELECT * FROM timers WHERE backup = 1 AND state = 'running' AND endsAt <= ?", Date.now() + 250)
      .toArray()
    for (const t of due) this.sql.exec("UPDATE timers SET state = 'rang' WHERE id = ?", t.id)
    await this.schedule()
    await Promise.all(due.map((t) => this.send(this.holders(t.id), 'ring', t)))
  }

  override async fetch(request: Request): Promise<Response> {
    const { pathname } = new URL(request.url)
    const route = `${request.method} ${pathname}`
    if (route === 'GET /state') return Response.json(this.state())
    const body = (await request.json().catch(() => null)) as Record<string, unknown> | null
    if (!body) throw new BadRequest('expected JSON')

    if (route === 'POST /devices') {
      this.sql.exec(
        `INSERT INTO devices (id, person, name, token) VALUES (?1,?2,?3,?4)
         ON CONFLICT (id) DO UPDATE SET person = ?2, name = ?3, token = COALESCE(?4, token)`,
        str(body.id, 'id'), str(body.person, 'person'), str(body.name, 'name'),
        body.token ? str(body.token, 'token', 400) : null,
      )
    } else if (route === 'POST /timers') {
      const endsAt = Number(body.endsAt)
      if (!Number.isFinite(endsAt) || endsAt <= Date.now()) throw new BadRequest('endsAt must be in the future')
      const id = str(body.id, 'id').toUpperCase()
      const from = str(body.deviceId, 'deviceId')
      const wanted = Array.isArray(body.targets) ? body.targets.map(String) : [from]
      this.sql.exec(
        'INSERT OR IGNORE INTO timers (id, label, endsAt, createdBy, backup) VALUES (?,?,?,?,?)',
        id, str(body.label, 'label'), endsAt, from, body.backup ? 1 : 0,
      )
      for (const d of wanted) this.sql.exec('INSERT OR IGNORE INTO targets VALUES (?,?)', id, d)
      await this.schedule()
      // The phone that made the timer has already set its own alarm.
      await this.send(this.holders(id).filter((d) => d.id !== from), 'set', this.timer(id))
    } else if (route === 'POST /dismiss' || route === 'POST /cancel') {
      const t = this.timer(str(body.id, 'id').toUpperCase())
      const from = str(body.deviceId, 'deviceId')
      if (!t) return Response.json({ error: 'no such timer' }, { status: 404 })
      const holders = this.holders(t.id)
      const all = pathname === '/cancel'
      const person = this.sql.exec<Device>('SELECT * FROM devices WHERE id = ?', from).toArray()[0]?.person
      if (all) this.sql.exec("UPDATE timers SET state = 'cancelled' WHERE id = ?", t.id)
      this.log(all ? 'cancelled' : 'dismissed', t.id, from, '', Number(body.at) || Date.now())
      await this.schedule()
      // Dismissing silences only that person's devices; cancelling stops it for everyone.
      await this.send(holders.filter((d) => d.id !== from && (all || d.person === person)), 'stop', t)
    } else if (route === 'POST /events') {
      this.log(str(body.kind, 'kind'), body.timerId ? str(body.timerId, 'timerId').toUpperCase() : null,
        str(body.deviceId, 'deviceId'), String(body.detail ?? ''), Number(body.at) || Date.now())
    } else if (route === 'POST /reset') {
      this.sql.exec('DELETE FROM timers; DELETE FROM targets; DELETE FROM events;')
      if (body.smoke) this.sql.exec("DELETE FROM devices WHERE id LIKE 'smoke-%'")
      await this.schedule()
    } else return new Response('not found', { status: 404 })
    return Response.json(this.state())
  }

  private state() {
    return {
      now: Date.now(),
      pushReady: Boolean(this.env.APNS_KEY && this.env.APNS_KEY_ID),
      devices: this.sql.exec<Device>('SELECT * FROM devices ORDER BY person, name').toArray()
        .map(({ token, ...d }) => ({ ...d, canPush: token !== null })),
      timers: this.sql.exec<Timer>('SELECT * FROM timers ORDER BY endsAt').toArray()
        .map((t) => ({ ...t, backup: Boolean(t.backup), targets: this.holders(t.id).map((d) => d.id) })),
      // `late`: seconds between the timer's end and the event.
      events: this.sql.exec(
        `SELECT e.n, e.at, e.timerId, e.deviceId, e.kind, e.detail, t.label, d.name AS device,
           ROUND((e.at - t.endsAt) / 1000.0, 1) AS late
         FROM events e LEFT JOIN timers t ON t.id = e.timerId LEFT JOIN devices d ON d.id = e.deviceId
         ORDER BY e.n DESC LIMIT 300`).toArray(),
    }
  }
}

const digest = (s: string) => crypto.subtle.digest('SHA-256', new TextEncoder().encode(s))

export default {
  async fetch(request, env) {
    const sent = request.headers.get('authorization') ?? ''
    const [a, b] = await Promise.all([digest(sent), digest(`Bearer ${env.TEST_KEY}`)])
    if (!env.TEST_KEY || !crypto.subtle.timingSafeEqual(a, b)) return new Response('unauthorized', { status: 401 })
    try {
      return await env.HOUSEHOLD.get(env.HOUSEHOLD.idFromName('test')).fetch(request)
    } catch (e) {
      // Errors cross the object boundary as plain Errors, so match on the message shape.
      const message = (e as Error).message
      const bad = /missing or too long|must be in the future|expected JSON/.test(message)
      if (!bad) console.error(e)
      return Response.json({ error: bad ? message : 'server error' }, { status: bad ? 400 : 500 })
    }
  },
} satisfies ExportedHandler<Env>
