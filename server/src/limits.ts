import { HttpError, type Env } from './env'

const slow = () => new HttpError(429, 'slow_down', 'Too many requests. Try again in a minute.')

/** For each person, over all their keys and AI apps. */
export async function countRequest(env: Env, user: string) {
  if (env.PERSON_LIMIT && !(await env.PERSON_LIMIT.limit({ key: user })).success) throw slow()
}

/** For each address that sends keys or tokens that aren't right. */
export async function countBadKey(env: Env, request: Request) {
  const ip = request.headers.get('cf-connecting-ip')
  if (env.GUESS_LIMIT && ip && !(await env.GUESS_LIMIT.limit({ key: ip })).success) throw slow()
}
