import { cloudflareTest, readD1Migrations } from '@cloudflare/vitest-pool-workers'
import { defineConfig } from 'vitest/config'

export default defineConfig(async () => ({
  plugins: [
    cloudflareTest({
      main: './src/index.ts',
      miniflare: {
        compatibilityDate: '2026-08-22',
        d1Databases: ['DB'],
        bindings: {
          MIGRATIONS: await readD1Migrations(new URL('./migrations', import.meta.url).pathname),
          AUTH_URL: 'https://auth.test',
          PUBLIC_URL: 'https://timers.test',
          APPLE_APP_ID: 'TEAM.app',
        },
        // A stand-in accounts service: "Bearer ari" is Ari.
        serviceBindings: {
          AUTH: (request: Request) => {
            const id = request.headers.get('authorization')?.replace('Bearer ', '')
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
