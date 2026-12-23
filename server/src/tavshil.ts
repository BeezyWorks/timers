import { WorkerEntrypoint } from 'cloudflare:workers'

import { HttpError, type Env } from './env'
import * as timers from './timers'

/** Shown as "from Tavshil", and how Tavshil's timers are told apart from the rest. */
const SOURCE = 'Tavshil'

/**
 * What Tavshil's Worker can do, over a service binding: nothing on the internet can reach this. Tavshil has already
 * checked who the person is, which is why an id is enough. It sees and changes only the timers made in it.
 *
 * Refusals come back as values, since errors lose their type on the way.
 */
export class TavshilTimers extends WorkerEntrypoint<Env> {
  /** The person's Tavshil timers, or null if they have no phone with this app. */
  async list(userId: string) {
    const user = await this.linked(userId)
    return user && this.theirs(user)
  }

  /** `op` is what `POST /v1/timers` takes. A new timer is shared or private as the person's settings say. */
  async act(userId: string, op: Record<string, unknown>) {
    const user = await this.linked(userId)
    if (!user) return null
    try {
      if (op.op === 'start') {
        const shared = (await timers.getSettings(this.env, user))?.sharedByDefault === true
        await timers.act(this.env, user, null, { ...op, shared, people: [], source: SOURCE })
      } else if ((await this.theirs(user)).timers.some((t) => t.id === String(op.id).toUpperCase())) {
        await timers.act(this.env, user, null, op)
      }
      // One that isn't there is already over, and the list below says so.
      return await this.theirs(user)
    } catch (e) {
      if (e instanceof HttpError) return { refused: e.code, message: e.message }
      throw e
    }
  }

  /** Looks without making a household, so people who only use Tavshil leave no trace here. */
  private linked(userId: string) {
    return this.env.DB.prepare(
      `SELECT user_id AS id, name FROM members WHERE user_id = ?1
       AND EXISTS (SELECT 1 FROM devices WHERE user_id = ?1 AND platform IN ('ios', 'android') AND push_token IS NOT NULL)`,
    ).bind(userId).first<{ id: string; name: string }>()
  }

  private async theirs(user: { id: string; name: string }) {
    const all = await timers.list(this.env, user)
    return {
      now: all.now,
      timers: all.timers.filter((t) => t.source === SOURCE).map((t) => ({
        id: t.id, label: t.label, total: t.total, endsAt: t.endsAt, left: t.left, rings: t.rings,
        /** The person's own phones that were told about it, and whether each has set its alarm. */
        phones: t.people.find((p) => p.id === user.id)?.phones ?? [],
      })),
    }
  }
}
