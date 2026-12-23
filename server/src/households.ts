import { deleteSignIn, type User } from './auth'
import { HttpError, type Env } from './env'
import { beforeMoving, erase } from './timers'

const INVITE_DAYS = 7
/** No look-alikes (0/O, 1/I/L), since someone may read one out loud. */
const ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'

export const sha256 = async (s: string) =>
  [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))]
    .map((b) => b.toString(16).padStart(2, '0')).join('')

/** Codes are compared without spaces, dashes or case. */
export const normal = (code: string) => code.toUpperCase().replace(/[^A-Z0-9]/g, '')

export function newCode(): string {
  let code = ''
  while (code.length < 12) {
    // Drop the values that would make some letters likelier than others.
    for (const b of crypto.getRandomValues(new Uint8Array(24)))
      if (code.length < 12 && b < 256 - (256 % ALPHABET.length)) code += ALPHABET[b % ALPHABET.length]
  }
  return code
}

/** The person's household id. Everyone has one: signing in for the first time makes it. */
export async function householdOf(env: Env, user: User): Promise<string> {
  const find = () =>
    env.DB.prepare('SELECT household_id AS id, name FROM members WHERE user_id = ?').bind(user.id).first<{ id: string; name: string }>()
  const row = await find()
  if (row) {
    if (row.name !== user.name)
      await env.DB.prepare('UPDATE members SET name = ? WHERE user_id = ?').bind(user.name, user.id).run()
    return row.id
  }
  const id = crypto.randomUUID()
  // Two devices may sign in at once: the first membership wins, and the spare household is dropped.
  await env.DB.batch([
    env.DB.prepare('INSERT INTO households (id, created_at) VALUES (?, ?)').bind(id, Date.now()),
    env.DB.prepare('INSERT OR IGNORE INTO members (user_id, household_id, name, joined_at) VALUES (?, ?, ?, ?)')
      .bind(user.id, id, user.name, Date.now()),
    dropIfEmpty(env, id),
  ])
  return (await find())!.id
}

const dropIfEmpty = (env: Env, id: string) =>
  env.DB.prepare('DELETE FROM households WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM members WHERE household_id = ?1)').bind(id)
const dropInvites = (env: Env, id: string) =>
  env.DB.prepare('DELETE FROM invites WHERE household_id = ?1 AND NOT EXISTS (SELECT 1 FROM members WHERE household_id = ?1)').bind(id)

export async function me(env: Env, user: User) {
  const household = await householdOf(env, user)
  const [members, devices] = await env.DB.batch<Record<string, unknown>>([
    env.DB.prepare('SELECT user_id AS id, name FROM members WHERE household_id = ? ORDER BY joined_at, user_id').bind(household),
    env.DB.prepare(
      'SELECT id, name, platform, push_token IS NOT NULL AS canPush FROM devices WHERE user_id = ? ORDER BY name, id',
    ).bind(user.id),
  ])
  return {
    user,
    household: { id: household, members: members.results },
    devices: devices.results.map((d) => ({ ...d, canPush: Boolean(d.canPush) })),
  }
}

export async function createInvite(env: Env, user: User) {
  const household = await householdOf(env, user)
  const code = newCode()
  const expiresAt = Date.now() + INVITE_DAYS * 86_400_000
  await env.DB.batch([
    env.DB.prepare('DELETE FROM invites WHERE expires_at < ?').bind(Date.now()),
    env.DB.prepare('INSERT INTO invites (code_hash, household_id, created_by, expires_at) VALUES (?, ?, ?, ?)')
      .bind(await sha256(code), household, user.id, expiresAt),
  ])
  return { code: code.match(/.{4}/g)!.join('-'), url: `${env.PUBLIC_URL}/join/${code}`, expiresAt }
}

const badInvite = () => new HttpError(404, 'bad_invite', 'This invite has expired or was already used. Ask for a new one.')

async function openInvite(env: Env, code: string) {
  const hash = await sha256(normal(code))
  const row = await env.DB.prepare(
    `SELECT i.household_id AS household, m.name AS invitedBy FROM invites i
     JOIN members m ON m.user_id = i.created_by AND m.household_id = i.household_id
     WHERE i.code_hash = ? AND i.used_by IS NULL AND i.expires_at > ?`,
  ).bind(hash, Date.now()).first<{ household: string; invitedBy: string }>()
  if (!row) throw badInvite()
  return { ...row, hash }
}

/** What someone sees before joining: who asked them, and whether they'd leave other people behind. */
export async function previewInvite(env: Env, user: User, code: string) {
  const invite = await openInvite(env, code)
  const mine = await householdOf(env, user)
  const others = await env.DB.prepare('SELECT name FROM members WHERE household_id = ? AND user_id <> ? ORDER BY joined_at')
    .bind(mine, user.id).all<{ name: string }>()
  const already = mine === invite.household
  return { invitedBy: invite.invitedBy, alreadyMember: already, leaving: already ? [] : others.results.map((o) => o.name) }
}

export async function acceptInvite(env: Env, user: User, code: string) {
  const invite = await openInvite(env, code)
  const from = await householdOf(env, user)
  if (from === invite.household) return me(env, user)
  await beforeMoving(env, user)
  // One transaction: claim the invite, then move only if this person holds the claim.
  const [claim] = await env.DB.batch([
    env.DB.prepare('UPDATE invites SET used_by = ? WHERE code_hash = ? AND used_by IS NULL AND expires_at > ?')
      .bind(user.id, invite.hash, Date.now()),
    env.DB.prepare(
      `UPDATE members SET household_id = ?1, joined_at = ?2 WHERE user_id = ?3
       AND EXISTS (SELECT 1 FROM invites WHERE code_hash = ?4 AND used_by = ?3)`,
    ).bind(invite.household, Date.now(), user.id, invite.hash),
    dropInvites(env, from),
    dropIfEmpty(env, from),
  ])
  if (claim.meta.changes !== 1) throw badInvite()
  return me(env, user)
}

/** Leaving puts you back in a household of your own. */
export async function leaveHousehold(env: Env, user: User) {
  await beforeMoving(env, user)
  const from = await householdOf(env, user)
  const id = crypto.randomUUID()
  await env.DB.batch([
    env.DB.prepare('INSERT INTO households (id, created_at) VALUES (?, ?)').bind(id, Date.now()),
    env.DB.prepare('UPDATE members SET household_id = ?, joined_at = ? WHERE user_id = ?').bind(id, Date.now(), user.id),
    // Invites this person sent for the old household stop working with them.
    env.DB.prepare('DELETE FROM invites WHERE created_by = ?').bind(user.id),
    dropInvites(env, from),
    dropIfEmpty(env, from),
  ])
  return me(env, user)
}

/** Deletes the Baderech account, then everything here that belongs to it. */
export async function deleteAccount(request: Request, env: Env, user: User) {
  // First, because this is the part that can say no.
  await deleteSignIn(request, env)
  // Before the timers end, so their own phones aren't told to stop: what is set there still rings.
  await env.DB.prepare('DELETE FROM devices WHERE user_id = ?').bind(user.id).run()
  await env.DB.batch(['api_keys', 'hooks', 'hook_secrets'].map((t) => env.DB.prepare(`DELETE FROM ${t} WHERE user_id = ?`).bind(user.id)))
  await erase(env, user)
  const from = await householdOf(env, user)
  await env.DB.batch([
    env.DB.prepare('DELETE FROM settings WHERE user_id = ?').bind(user.id),
    env.DB.prepare('DELETE FROM links WHERE created_by = ?').bind(user.id),
    env.DB.prepare('DELETE FROM invites WHERE created_by = ?1 OR used_by = ?1').bind(user.id),
    env.DB.prepare('DELETE FROM members WHERE user_id = ?').bind(user.id),
    dropInvites(env, from),
    dropIfEmpty(env, from),
  ])
  return { ok: true }
}

export async function saveDevice(env: Env, user: User, id: string, body: Record<string, unknown>) {
  const text = (v: unknown, max: number) => (typeof v === 'string' && v.trim() && v.length <= max ? v.trim() : null)
  const name = text(body.name, 80)
  const platform = ['ios', 'watchos', 'android', 'wearos'].find((p) => p === body.platform) ?? null
  const token = text(body.pushToken, 400)
  if (!/^[0-9A-Fa-f-]{36}$/.test(id) || !name || !platform)
    throw new HttpError(400, 'bad_device', 'That device could not be saved.')
  // A phone that changes hands follows whoever signs in on it, and one push token is never two devices.
  await env.DB.batch([
    env.DB.prepare('DELETE FROM devices WHERE push_token = ? AND id <> ?').bind(token, id),
    env.DB.prepare(
      `INSERT INTO devices (id, user_id, name, platform, push_token, seen_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
       ON CONFLICT (id) DO UPDATE SET user_id = ?2, name = ?3, platform = ?4, seen_at = ?6,
         push_token = CASE WHEN user_id = ?2 THEN COALESCE(?5, push_token) ELSE ?5 END`,
    ).bind(id, user.id, name, platform, token, Date.now()),
  ])
  return me(env, user)
}

export async function removeDevice(env: Env, user: User, id: string) {
  await env.DB.prepare('DELETE FROM devices WHERE id = ? AND user_id = ?').bind(id, user.id).run()
  return me(env, user)
}
