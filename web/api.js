// Everything the page says to the server. `?demo` swaps in made-up answers.

/** `status` is 0 when the server couldn't be reached. */
export class Problem extends Error {
  constructor(status, message) {
    super(message)
    this.status = status
  }
}

async function call(method, path, body) {
  let res
  try {
    res = await fetch(path, {
      method, headers: body && { 'content-type': 'application/json' }, body: body && JSON.stringify(body), signal: AbortSignal.timeout(15_000),
    })
  } catch {
    throw new Problem(0, 'No connection.')
  }
  const answer = await res.json().catch(() => null)
  if (!res.ok) throw new Problem(res.status, answer?.message ?? 'Something went wrong. Try again.')
  return answer
}

const server = {
  me: () => call('GET', '/v1/me'),
  timers: () => call('GET', '/v1/timers'),
  /** One change. Answers with all the timers. */
  act: (op) => call('POST', '/v1/timers', op),
  settings: async () => (await call('GET', '/v1/settings')).settings,
  saveSettings: async (settings) => (await call('PUT', '/v1/settings', settings)).settings,
  invite: () => call('POST', '/v1/invites'),
  previewInvite: (code) => call('GET', `/v1/invites/${code}`),
  join: (code) => call('POST', `/v1/invites/${code}/accept`),
  leave: () => call('POST', '/v1/household/leave'),
  deleteAccount: () => call('DELETE', '/v1/me'),
  keys: () => call('GET', '/v1/keys'),
  /** The answer has the new `key`, which is never shown again. */
  makeKey: (name, canChange) => call('POST', '/v1/keys', { name, canChange }),
  deleteKey: (id) => call('DELETE', `/v1/keys/${id}`),
  hooks: () => call('GET', '/v1/hooks'),
  addHook: (url) => call('POST', '/v1/hooks', { url }),
  deleteHook: (id) => call('DELETE', `/v1/hooks/${id}`),
  signIn: (provider) => location.assign(`/sign-in/${provider}`),
  signOut: () => call('DELETE', '/session'),
}

export const api = new URLSearchParams(location.search).has('demo') ? (await import('./demo.js')).demo : server
