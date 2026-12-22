// Draws a tree of h() into the page, changing only what differs, so focus, typing and scrolling survive.

const SVG = new Set(['svg', 'circle', 'path', 'g'])
const PROPERTIES = new Set(['checked', 'disabled', 'hidden', 'value', 'selected'])

/** `key` ties a node to one thing, such as a timer, when lists change. `on…` props are listeners. */
export const h = (tag, props, ...kids) => ({ tag, props: props ?? {}, kids: kids.flat(Infinity).filter((k) => k || k === 0) })

export function draw(parent, ...kids) {
  const old = new Map([...parent.childNodes].map((node) => [node.key, node]))
  const count = {}
  const nodes = kids.flat(Infinity).filter((k) => k || k === 0).map((kid) => {
    const tag = kid.tag ?? '#text'
    const key = kid.props?.key ?? `${tag} ${(count[tag] = (count[tag] ?? 0) + 1)}`
    let node = old.get(key)
    if (node && node.nodeName.toLowerCase() === tag.toLowerCase()) old.delete(key)
    else {
      node = tag === '#text' ? document.createTextNode('')
        : SVG.has(tag) ? document.createElementNS('http://www.w3.org/2000/svg', tag) : document.createElement(tag)
      node.key = key
    }
    if (tag === '#text') {
      if (node.data !== String(kid)) node.data = kid
    } else {
      setProps(node, kid.props)
      draw(node, kid.kids)
    }
    return node
  })
  for (const node of old.values()) node.remove()
  nodes.forEach((node, i) => { if (parent.childNodes[i] !== node) parent.insertBefore(node, parent.childNodes[i] ?? null) })
}

function setProps(node, props) {
  const before = node.props ?? {}
  for (const name of new Set([...Object.keys(before), ...Object.keys(props)])) {
    const value = props[name]
    if (name === 'key') continue
    if (name.startsWith('on')) node[name] = value ?? null
    else if (PROPERTIES.has(name)) {
      // Leave a field alone while someone is typing in it.
      if (name === 'value' && node === document.activeElement) continue
      if (node[name] !== (value ?? '')) node[name] = value ?? ''
    } else if (before[name] !== value) {
      if (value === undefined || value === null || value === false) node.removeAttribute(name)
      else node.setAttribute(name, value === true ? '' : value)
    }
  }
  node.props = props
}
