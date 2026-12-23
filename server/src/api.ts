import { z } from 'zod'

import { change, newPomodoro, newTimer, one, overview, start, timerChange } from './control'
import { HttpError, type Env } from './env'
import { requireKey } from './keys'
import { countBadKey, countRequest } from './limits'

// `/api`: for people's own scripts, with a key they made. The docs are `web/developers.html`; what is there must keep working.

/** Scripts think in seconds as often as in minutes. */
const seconds = z.number().min(-604_800).max(604_800).optional()
const scriptTimer = newTimer.partial({ minutes: true }).extend({ seconds })
const scriptChange = timerChange.extend({ seconds })

function read<T extends z.ZodType>(schema: T, body: unknown): z.output<T> {
  const parsed = schema.safeParse(body)
  if (parsed.success) return parsed.data
  throw new HttpError(400, 'bad_request', problems(parsed.error))
}
export const problems = (error: z.ZodError) =>
  error.issues.slice(0, 5).map((i) => (i.path.length ? `${i.path.join('.')}: ${i.message}` : i.message)).join('; ')

export async function scripts(request: Request, env: Env, path: string): Promise<Response> {
  const { caller, canChange, source } = await requireKey(request, env).catch(async (e) => {
    await countBadKey(env, request)
    throw e
  })
  await countRequest(env, caller.id)
  const answer = (body: unknown, status = 200) => Response.json(body, { status, headers: { 'cache-control': 'no-store' } })
  const id = /^\/timers\/([0-9A-Fa-f-]{36})$/.exec(path)?.[1]

  if (request.method === 'GET') {
    if (path === '/timers') return answer(await overview(env, caller))
    if (id) return answer({ timer: await one(env, caller, id) })
  }
  if (request.method === 'POST' && (path === '/timers' || path === '/pomodoros' || id)) {
    if (!canChange) throw new HttpError(403, 'read_only', 'This key can only read.')
    const body = await request.json().catch(() => { throw new HttpError(400, 'bad_request', 'Send JSON.') })
    if (id) {
      const { seconds, ...c } = read(scriptChange, body)
      return answer({ timer: await change(env, caller, id, seconds === undefined ? c : { ...c, minutes: seconds / 60 }) })
    }
    if (path === '/pomodoros') {
      const { ringFor, showToHousehold, webhook, ...pomodoro } = read(newPomodoro, body)
      return answer({ timer: (await start(env, caller, source, [{ ringFor, showToHousehold, webhook, pomodoro }])).started[0] }, 201)
    }
    const { minutes, seconds, ...rest } = read(scriptTimer, body)
    if ((minutes === undefined) === (seconds === undefined)) throw new HttpError(400, 'bad_request', 'Send minutes or seconds.')
    const ms = minutes === undefined ? seconds! * 1000 : minutes * 60_000
    if (ms <= 0) throw new HttpError(400, 'bad_request', 'seconds must be more than 0.')
    return answer({ timer: (await start(env, caller, source, [{ ...rest, ms }])).started[0] }, 201)
  }
  throw new HttpError(404, 'not_found', 'There is nothing at that address. See timers.baderech.app/developers.')
}
