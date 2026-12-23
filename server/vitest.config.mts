import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-pool-workers'
import { generateKeyPairSync } from 'node:crypto'
import { defineConfig } from 'vitest/config'

// A stand-in for Apple: it keeps what it was sent, and a test reads and clears that at push.test. Phones whose token
// starts with "dead" are gone; "dev" ones only exist on the sandbox host.
let pushes: unknown[] = []
// Webhooks go to <test>.hook.example, and the test reads them with a GET. The path is the status to answer with.
const calls: Record<string, unknown[]> = {}
async function outside(request: Request) {
  const url = new URL(request.url)
  if (url.host.endsWith('.hook.example')) {
    const inbox = (calls[url.host] ??= [])
    if (request.method === 'GET') return Response.json(inbox.splice(0))
    inbox.push({ path: url.pathname, headers: Object.fromEntries(request.headers), text: await request.text() })
    return new Response(null, { status: Number(url.pathname.slice(1)) || 200 })
  }
  if (url.host === 'push.test') {
    // Test files run side by side, so links.test.ts and android.test.ts have inboxes of their own.
    const inbox = (p: any) => (p.token.startsWith('link_') ? '/link' : p.token.startsWith('and_') ? '/android' : '/')
    const mine = (p: any) => inbox(p) === url.pathname
    const read = pushes.filter(mine)
    pushes = pushes.filter((p) => !mine(p))
    return Response.json(read)
  }
  // Google's two: one for the access token, one for the pushes.
  if (url.host === 'oauth2.googleapis.com') return Response.json({ access_token: 'google', expires_in: 3600 })
  if (url.host === 'fcm.googleapis.com') {
    const { message } = (await request.json()) as any
    if (request.headers.get('authorization') !== 'Bearer google' || url.pathname !== '/v1/projects/fire/messages:send') return new Response('{}', { status: 403 })
    if (message.token.includes('dead')) return Response.json({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 })
    pushes.push(message)
    return Response.json({})
  }
  const token = url.pathname.split('/').pop()!
  const sandbox = url.host.includes('sandbox')
  if (token.startsWith('dead') || token.startsWith('dev') !== sandbox)
    return Response.json({ reason: 'BadDeviceToken' }, { status: 400 })
  pushes.push({ token, topic: request.headers.get('apns-topic'), type: request.headers.get('apns-push-type'), ...((await request.json()) as object) })
  return new Response()
}
const apnsKey = generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey.export({ type: 'pkcs8', format: 'pem' })

// The accounts service's key for AI apps' tokens. Tests get the private half to sign their own.
const tokenKeys = generateKeyPairSync('ed25519')
const tokenKey = tokenKeys.privateKey.export({ type: 'pkcs8', format: 'pem' })

const fcmKey = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' })

export default defineConfig(async () => ({
  plugins: [
    cloudflareTest({
      main: './src/index.ts',
      miniflare: {
        compatibilityDate: '2026-08-22',
        d1Databases: ['DB'],
        durableObjects: { TIMERS: { className: 'TimerBox', useSQLite: true } },
        bindings: {
          MIGRATIONS: await readD1Migrations(new URL('./migrations', import.meta.url).pathname),
          AUTH_URL: 'https://auth.test',
          PUBLIC_URL: 'https://timers.test',
          APPLE_APP_ID: 'TEAM.app',
          APNS_TEAM_ID: 'TEAM',
          APNS_KEY: apnsKey,
          APNS_KEY_ID: 'KEY',
          APNS_TOPIC: 'app',
          ANDROID_PACKAGE: 'app',
          ANDROID_CERTS: 'AA:BB,CC:DD',
          FCM_SERVICE_ACCOUNT: JSON.stringify({ project_id: 'fire', client_email: 'x@fire', private_key: fcmKey }),
          TOKEN_KEY: tokenKey,
          BOARD_KEY: 'board-key',
          BOARD_USER: 'ari',
        },
        outboundService: outside,
        // A stand-in accounts service: "Bearer ari" is Ari.
        serviceBindings: {
          AUTH: async (request: Request) => {
            if (request.url.endsWith('/jwks')) return Response.json({ keys: [{ ...tokenKeys.publicKey.export({ format: 'jwk' }), kid: 'k1', alg: 'EdDSA' }] })
            if (request.url.includes('/oauth2/public-client')) return Response.json({ client_name: new URL(request.url).searchParams.get('client_id') })
            // One-time code "code-ari" signs in Ari.
            if (request.url.endsWith('/one-time-token/verify')) {
              const { token } = (await request.json()) as { token: string }
              if (!token.startsWith('code-')) return new Response('', { status: 400 })
              return new Response('{}', { headers: { 'set-auth-token': token.slice(5) } })
            }
            const id = request.headers.get('authorization')?.replace('Bearer ', '')
            // Eve signed in long ago.
            if (request.url.endsWith('/delete-user'))
              return id === 'eve' ? Response.json({ code: 'SESSION_EXPIRED' }, { status: 400 }) : Response.json({ success: true })
            if (id === 'outage') return new Response('', { status: 502 })
            if (!id || id === 'expired') return new Response('null')
            return Response.json({ user: { id, name: id[0].toUpperCase() + id.slice(1) } })
          },
        },
      },
    }),
  ],
  test: { include: ['test/*.test.ts'] },
}))
