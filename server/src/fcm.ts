import type { PushResult } from './apns'

export interface FcmEnv {
  /** The key file of a Firebase service account, as JSON. Without it no Android device gets a push. */
  FCM_SERVICE_ACCOUNT?: string
}
type Account = { project_id: string; client_email: string; private_key: string }

const b64url = (data: ArrayBuffer | string) => {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : new Uint8Array(data)
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

let cached: { token: string; until: number } | null = null

/** Google's access token, good for an hour. Asked for again a little before it runs out. */
async function accessToken(account: Account): Promise<string> {
  if (cached && cached.until > Date.now()) return cached.token
  const der = Uint8Array.from(atob(account.private_key.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0))
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'])
  const now = Math.floor(Date.now() / 1000)
  const url = 'https://oauth2.googleapis.com/token'
  const claims = { iss: account.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud: url, iat: now, exp: now + 3600 }
  const text = `${b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }))}.${b64url(JSON.stringify(claims))}`
  const assertion = `${text}.${b64url(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(text)))}`
  const res = await fetch(url, { method: 'POST', body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }) })
  if (!res.ok) throw new Error(`no access token: ${res.status}`)
  const { access_token, expires_in } = (await res.json()) as { access_token: string; expires_in: number }
  cached = { token: access_token, until: Date.now() + (expires_in - 300) * 1000 }
  return access_token
}

/**
 * Sends one push to an Android phone or a Wear OS watch. It carries only data: the app sets the alarm and draws every
 * notification itself, even when it was closed. Google keeps at most four collapsed pushes for a phone that is off, so
 * ones about timers aren't collapsed; each has its change number, and the phone ignores old news.
 */
export async function pushAndroid(
  env: FcmEnv, token: string, data: Record<string, string>, opts: { expires: number; collapse?: string },
): Promise<PushResult> {
  if (!env.FCM_SERVICE_ACCOUNT) return 'failed'
  try {
    const account = JSON.parse(env.FCM_SERVICE_ACCOUNT) as Account
    const ttl = Math.max(0, Math.min(28 * 86_400, Math.floor((opts.expires - Date.now()) / 1000)))
    const send = async () =>
      fetch(`https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`, {
        method: 'POST',
        headers: { authorization: `Bearer ${await accessToken(account)}`, 'content-type': 'application/json' },
        body: JSON.stringify({
          message: { token, data, android: { priority: 'HIGH', ttl: `${ttl}s`, ...(opts.collapse ? { collapse_key: opts.collapse } : {}) } },
        }),
      })
    let res = await send()
    if (res.status === 401) cached = null
    if (res.status >= 500 || res.status === 429 || res.status === 401) res = await send()
    if (res.ok) return 'ok'
    const { error } = (await res.json().catch(() => ({}))) as { error?: { status?: string; details?: { errorCode?: string }[] } }
    if (error?.details?.some((d) => d.errorCode === 'UNREGISTERED')) return 'gone'
    console.error('push refused', res.status, error?.status)
  } catch (e) {
    console.error('push failed', (e as Error).message)
  }
  return 'failed'
}
