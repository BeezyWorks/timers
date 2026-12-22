export interface ApnsEnv {
  APNS_KEY?: string
  APNS_KEY_ID?: string
  APNS_TEAM_ID: string
  APNS_TOPIC: string
}

const b64url = (data: ArrayBuffer | string) => {
  const bytes = typeof data === 'string' ? new TextEncoder().encode(data) : new Uint8Array(data)
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

let cached: { jwt: string; at: number } | null = null

/** Apple's provider token. Reused for 40 minutes: Apple rejects ones refreshed too often or over an hour old. */
async function providerToken(env: ApnsEnv): Promise<string> {
  if (cached && Date.now() - cached.at < 40 * 60_000) return cached.jwt
  const der = Uint8Array.from(atob(env.APNS_KEY!.replace(/-----[^-]+-----|\s/g, '')), (c) => c.charCodeAt(0))
  const alg = { name: 'ECDSA', namedCurve: 'P-256' }
  const key = await crypto.subtle.importKey('pkcs8', der, alg, false, ['sign'])
  const head = b64url(JSON.stringify({ alg: 'ES256', kid: env.APNS_KEY_ID }))
  const body = b64url(JSON.stringify({ iss: env.APNS_TEAM_ID, iat: Math.floor(Date.now() / 1000) }))
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(`${head}.${body}`))
  cached = { jwt: `${head}.${body}.${b64url(sig)}`, at: Date.now() }
  return cached.jwt
}

/** Sends one push. Returns "ok" or why it failed. Xcode builds and TestFlight builds use different Apple hosts, so try both. */
export async function push(env: ApnsEnv, token: string, payload: unknown): Promise<string> {
  if (!env.APNS_KEY || !env.APNS_KEY_ID) return 'no push key on the Worker yet'
  let result = ''
  for (const host of ['api.sandbox.push.apple.com', 'api.push.apple.com']) {
    try {
      const res = await fetch(`https://${host}/3/device/${token}`, {
        method: 'POST',
        headers: {
          authorization: `bearer ${await providerToken(env)}`,
          'apns-topic': env.APNS_TOPIC,
          'apns-push-type': 'alert',
          'apns-priority': '10',
        },
        body: JSON.stringify(payload),
      })
      if (res.ok) return 'ok'
      const reason = ((await res.json().catch(() => ({}))) as { reason?: string }).reason
      result = `${res.status} ${reason ?? ''}`.trim()
      if (reason !== 'BadDeviceToken' && reason !== 'BadEnvironmentKeyInToken') return result
    } catch (e) {
      return `push error: ${(e as Error).message}`
    }
  }
  return result
}
