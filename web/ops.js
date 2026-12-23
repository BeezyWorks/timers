// What a change does to the list of timers. The page uses it to show a change before the server has answered.

export const left = (t, now) => (t.endsAt === null ? t.left : Math.max(0, t.endsAt - now))
export const isPaused = (t) => t.endsAt === null
export const isOver = (t, now) => t.endsAt !== null && t.endsAt <= now

/** A new list with `op` done by `me`. */
export function apply(timers, op, me) {
  if (op.op === 'start') {
    if (timers.some((t) => t.id === op.id)) return timers
    const people = [me, ...(op.people ?? [])].map((id) => ({ id, dismissed: false, phones: [] }))
    return [...timers, {
      id: op.id, label: op.label, owner: me, shared: op.shared, total: op.total, endsAt: op.endsAt, left: null, source: null, rings: true, people, offeredBy: null, asked: [],
    }]
  }
  return timers.flatMap((old) => {
    if (old.id !== op.id) return [old]
    const t = { ...old, people: old.people.map((p) => ({ ...p })) }
    const add = (id) => {
      const p = t.people.find((p) => p.id === id)
      if (p) p.dismissed = false
      else t.people.push({ id, dismissed: false, phones: [] })
    }
    switch (op.op) {
      case 'time':
        Object.assign(t, { total: op.total, endsAt: op.endsAt ?? null, left: op.left ?? null })
        for (const p of t.people) p.dismissed = false
        t.rings = t.people.some((p) => p.id === me)
        return [t]
      case 'label': return [{ ...t, label: op.label }]
      case 'share': return [{ ...t, shared: op.shared }]
      case 'push': add(op.person); return [t]
      case 'ring':
        t.rings = op.on
        t.offeredBy = null
        if (op.on) add(me)
        else t.people = t.people.filter((p) => p.id !== me)
        return t.shared || t.rings ? [t] : []
      case 'dismiss':
        for (const p of t.people) if (p.id === me) p.dismissed = true
        t.rings = false
        return t.people.every((p) => p.dismissed) ? [] : [t]
      default: return []
    }
  })
}
