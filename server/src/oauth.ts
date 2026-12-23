import { createLocalJWKSet, errors, jwtVerify, type JSONWebKeySet, type JWTPayload } from 'jose'

import type { Env } from './env'

// The accounts Worker signs people in for AI apps and gives the app a token (a JWT) made for our /mcp and nothing else.
// Those tokens aren't sessions: `requireUser` turns them away, and /mcp turns sessions away. Beitecha and Tavshil do the same.

const SCOPE = 'timers:write'
const KEYS_FOR = 5 * 60_000
/** A token signed with a key we don't know may mean new keys, but don't let bad tokens make us ask all the time. */
const ASK_AGAIN = 10_000

const issuer = (env: Env) => `${env.AUTH_URL}/api/auth`
const resource = (env: Env) => `${env.PUBLIC_URL}/mcp`

const accounts = (env: Env, path: string) => (env.AUTH ? env.AUTH.fetch(`${env.AUTH_URL}${path}`) : fetch(`${env.AUTH_URL}${path}`))

let keys: { set: JSONWebKeySet; at: number } | null = null

async function loadKeys(env: Env): Promise<JSONWebKeySet> {
  const res = await accounts(env, '/api/auth/jwks')
  const set = res.ok ? ((await res.json().catch(() => null)) as JSONWebKeySet | null) : null
  if (!Array.isArray(set?.keys)) throw new Error(`accounts keys: ${res.status}`)
  keys = { set, at: Date.now() }
  return set
}

/** Who a token is for and which app has it. Null if the token isn't good. Throws if accounts can't be reached. */
export async function readToken(env: Env, token: string): Promise<{ user: string; client: string } | 'scope' | null> {
  const verify = async (set: JSONWebKeySet) => (await jwtVerify(token, createLocalJWKSet(set), {
    issuer: issuer(env), audience: resource(env), algorithms: ['EdDSA', 'ES256', 'RS256'], clockTolerance: 30, requiredClaims: ['sub', 'exp'],
  })).payload
  let claims: JWTPayload
  try {
    const set = keys && Date.now() - keys.at < KEYS_FOR ? keys.set : await loadKeys(env)
    claims = await verify(set).catch(async (e) => {
      if (!(e instanceof errors.JWKSNoMatchingKey) || Date.now() - keys!.at < ASK_AGAIN) throw e
      return verify(await loadKeys(env))
    })
  } catch (e) {
    if (e instanceof errors.JOSEError) return null
    throw e
  }
  const client = claims.azp ?? claims.client_id
  // `cnf` ties a token to a key the app must prove it has, which we can't check.
  if (claims.cnf || typeof claims.sub !== 'string' || typeof client !== 'string') return null
  if (!String(claims.scope ?? '').split(' ').includes(SCOPE)) return 'scope'
  return { user: claims.sub, client }
}

const names = new Map<string, string>()
/** What the app calls itself, like "Claude". It is only shown, never trusted. */
export async function appName(env: Env, client: string): Promise<string> {
  const known = names.get(client)
  if (known) return known
  const res = await accounts(env, `/api/auth/oauth2/public-client?client_id=${encodeURIComponent(client)}`).catch(() => null)
  const body = res?.ok ? ((await res.json().catch(() => null)) as { client_name?: unknown } | null) : null
  if (typeof body?.client_name !== 'string' || !body.client_name.trim()) return 'AI'
  if (names.size > 500) names.clear()
  names.set(client, body.client_name.trim())
  return body.client_name.trim()
}

export const resourceMetadata = (env: Env) => Response.json({
  resource: resource(env), authorization_servers: [issuer(env)], scopes_supported: [SCOPE], bearer_methods_supported: ['header'],
}, { headers: { 'cache-control': 'public, max-age=300' } })

/** Sends the app to sign in, or to ask for the permission it lacks. */
export function challenge(env: Env, why: 'missing' | 'invalid_token' | 'insufficient_scope'): Response {
  const parts = [why !== 'missing' && `error="${why}"`, `scope="${SCOPE}"`, `resource_metadata="${env.PUBLIC_URL}/.well-known/oauth-protected-resource/mcp"`]
  return Response.json({ error: why === 'missing' ? 'unauthorized' : why, error_description: 'Sign in to use All the Timers.' }, {
    status: why === 'insufficient_scope' ? 403 : 401, headers: { 'www-authenticate': `Bearer ${parts.filter(Boolean).join(', ')}` },
  })
}
