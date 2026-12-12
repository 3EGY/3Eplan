// The viewer's plan: the core's layered drawing (SVG), moved with a finger or the mouse, with the lamps' light on the
// floors and a dot on each switch and lamp to tap
import type { Lamp, Meta, Switch } from './light'

const NS = 'http://www.w3.org/2000/svg'

function el<K extends keyof SVGElementTagNameMap>(name: K, attrs: Record<string, string | number> = {}): SVGElementTagNameMap[K] {
  const e = document.createElementNS(NS, name)
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, String(v))
  return e
}

const pathOf = (pts: { x: number; y: number }[]) => 'M' + pts.map((p) => `${p.x},${-p.y}`).join('L') + 'Z'

export interface PlanLook {
  hidden: Set<string>
  levels: number[]
  /** 0 at night … 1 in full day */
  share: number
  switchOn: Map<string, boolean>
}

export class PlanView {
  private svg: SVGSVGElement
  private content: SVGGElement
  private dark: SVGGElement
  private glows: SVGGElement
  private marks: SVGGElement
  private k = 1
  private t = { x: 0, y: 0 }
  private pointers = new Map<number, { x: number; y: number }>()
  private moved = 0
  private pinch: { d: number; k: number } | null = null
  onSwitch?: (w: Switch) => void
  onLamp?: (l: Lamp) => void
  onEmpty?: () => void

  constructor(private host: HTMLElement, svgText: string, private meta: Meta) {
    host.innerHTML = svgText
    const svg = host.querySelector('svg')
    if (!svg) throw new Error('No plan')
    this.svg = svg
    svg.classList.add('plan')
    svg.setAttribute('preserveAspectRatio', 'xMidYMid meet')
    // Room for the edges
    const [x0, y0, x1, y1] = meta.bounds
    const pad = Math.max(x1 - x0, y1 - y0) * 0.04
    svg.setAttribute('viewBox', `${x0 - pad} ${-y1 - pad} ${x1 - x0 + 2 * pad} ${y1 - y0 + 2 * pad}`)
    this.content = el('g')
    for (const c of [...svg.childNodes]) this.content.appendChild(c)
    svg.appendChild(this.content)

    const defs = el('defs')
    svg.prepend(defs)
    for (const [i, r] of meta.rooms.entries()) {
      if (r.floorPolygon.length < 3) continue
      const clip = el('clipPath', { id: `e3room${i}` })
      clip.appendChild(el('path', { d: pathOf(r.floorPolygon) }))
      defs.appendChild(clip)
    }
    for (const color of new Set(meta.lamps.map((l) => l.color))) {
      const g = el('radialGradient', { id: this.gradient(color) })
      for (const [at, o] of [[0, 1], [0.35, 0.62], [0.7, 0.2], [1, 0]]) g.appendChild(el('stop', { offset: at, 'stop-color': color, 'stop-opacity': o }))
      defs.appendChild(g)
    }

    // The dark of the night and the light of the lamps lie on the floors, under the walls and the writing
    this.dark = el('g', { class: 'dark' })
    for (const r of meta.rooms) if (r.floorPolygon.length >= 3) this.dark.appendChild(el('path', { d: pathOf(r.floorPolygon) }))
    this.glows = el('g', { class: 'glows' })
    const floor = this.content.querySelector('g[data-layer="A-FLOOR"]')
    if (floor) floor.after(this.dark, this.glows)
    else this.content.prepend(this.dark, this.glows)
    this.marks = el('g', { class: 'marks' })
    this.content.appendChild(this.marks)

    svg.addEventListener('pointerdown', this.down)
    svg.addEventListener('pointermove', this.move)
    svg.addEventListener('pointerup', this.up)
    svg.addEventListener('pointercancel', this.up)
    svg.addEventListener('wheel', this.wheel, { passive: false })
  }

  private gradient(color: string) { return 'e3glow' + color.replace('#', '') }

  show(look: PlanLook) {
    for (const g of this.content.querySelectorAll<SVGGElement>('g[data-layer]')) g.style.display = look.hidden.has(g.dataset.layer ?? '') ? 'none' : ''
    this.dark.style.opacity = String(0.62 * (1 - look.share))
    this.dark.style.display = look.hidden.has('A-FLOOR') ? 'none' : ''
    this.glows.replaceChildren()
    const rooms = new Map(this.meta.rooms.map((r, i) => [r.id, i]))
    this.meta.lamps.forEach((l, i) => {
      const level = look.levels[i]
      if (!(level > 0)) return
      const radius = Math.min(4.2, Math.max(0.9, Math.sqrt(l.lumens * level) / 13))
      const c = el('circle', { cx: l.at.x, cy: -l.at.y, r: radius, fill: `url(#${this.gradient(l.color)})`, opacity: Math.min(1, 0.25 + 0.75 * level) })
      const room = l.roomId ? rooms.get(l.roomId) : undefined
      if (room !== undefined && this.meta.rooms[room].floorPolygon.length >= 3) c.setAttribute('clip-path', `url(#e3room${room})`)
      this.glows.appendChild(c)
    })
    this.marks.replaceChildren()
    this.meta.lamps.forEach((l, i) => {
      const on = look.levels[i] > 0
      const dot = el('circle', { cx: l.at.x, cy: -l.at.y, r: 0.075, class: 'lampdot' + (on ? ' on' : ''), fill: on ? l.color : '#9aa3b2' })
      dot.dataset.lamp = l.id
      this.marks.appendChild(dot)
    })
    for (const w of this.meta.switches) {
      const on = look.switchOn.get(w.id) ?? false
      const x = w.at.x - w.outward.x * 0.06, y = w.at.y - w.outward.y * 0.06
      const dot = el('circle', { cx: x, cy: -y, r: 0.11, class: 'switchdot' + (on ? ' on' : '') })
      dot.dataset.switch = w.id
      this.marks.appendChild(dot)
    }
  }

  // MARK: - Moving about

  private place() {
    this.content.setAttribute('transform', `translate(${this.t.x} ${this.t.y}) scale(${this.k})`)
  }

  /** The point of the drawing's own space under the screen point */
  private at(x: number, y: number) {
    const m = this.svg.getScreenCTM()
    if (!m) return { x: 0, y: 0 }
    const p = new DOMPoint(x, y).matrixTransform(m.inverse())
    return { x: p.x, y: p.y }
  }

  private zoom(f: number, x: number, y: number) {
    const k = Math.min(40, Math.max(0.4, this.k * f))
    f = k / this.k
    const p = this.at(x, y)
    this.t = { x: p.x - (p.x - this.t.x) * f, y: p.y - (p.y - this.t.y) * f }
    this.k = k
    this.place()
  }

  fit() {
    this.k = 1
    this.t = { x: 0, y: 0 }
    this.place()
  }

  zoomBy(f: number) {
    const r = this.svg.getBoundingClientRect()
    this.zoom(f, r.left + r.width / 2, r.top + r.height / 2)
  }

  private wheel = (e: WheelEvent) => {
    e.preventDefault()
    this.zoom(Math.exp(-e.deltaY * (e.deltaMode === 1 ? 0.05 : 0.0018)), e.clientX, e.clientY)
  }

  private down = (e: PointerEvent) => {
    this.svg.setPointerCapture(e.pointerId)
    this.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY })
    if (this.pointers.size === 1) this.moved = 0
    if (this.pointers.size === 2) {
      const [a, b] = [...this.pointers.values()]
      this.pinch = { d: Math.hypot(a.x - b.x, a.y - b.y), k: this.k }
    }
  }

  private move = (e: PointerEvent) => {
    const last = this.pointers.get(e.pointerId)
    if (!last) return
    const now = { x: e.clientX, y: e.clientY }
    this.pointers.set(e.pointerId, now)
    if (this.pointers.size >= 2 && this.pinch) {
      const [a, b] = [...this.pointers.values()]
      const d = Math.hypot(a.x - b.x, a.y - b.y)
      this.moved += 10
      this.zoom((this.pinch.k * d) / Math.max(1, this.pinch.d) / this.k, (a.x + b.x) / 2, (a.y + b.y) / 2)
      return
    }
    const p = this.at(now.x, now.y), q = this.at(last.x, last.y)
    this.moved += Math.hypot(now.x - last.x, now.y - last.y)
    this.t = { x: this.t.x + p.x - q.x, y: this.t.y + p.y - q.y }
    this.place()
  }

  private up = (e: PointerEvent) => {
    const had = this.pointers.delete(e.pointerId)
    if (this.pointers.size < 2) this.pinch = null
    if (!had || this.pointers.size > 0 || this.moved > 6 || e.type === 'pointercancel') return
    // A tap: what is under the finger, a little around it on a phone
    const hit = this.hit(e.clientX, e.clientY, e.pointerType === 'touch' ? 14 : 6)
    if (hit?.dataset.switch) {
      const w = this.meta.switches.find((x) => x.id === hit.dataset.switch)
      if (w) return this.onSwitch?.(w)
    }
    if (hit?.dataset.lamp) {
      const l = this.meta.lamps.find((x) => x.id === hit.dataset.lamp)
      if (l) return this.onLamp?.(l)
    }
    this.onEmpty?.()
  }

  private hit(x: number, y: number, slack: number): SVGElement | null {
    let best: SVGElement | null = null, far = slack
    for (const d of this.marks.querySelectorAll<SVGCircleElement>('circle')) {
      const r = d.getBoundingClientRect()
      const dist = Math.hypot(r.left + r.width / 2 - x, r.top + r.height / 2 - y) - r.width / 2
      if (dist <= far) {
        far = dist
        best = d
      }
    }
    return best
  }

  dispose() {
    this.svg.removeEventListener('wheel', this.wheel)
    this.host.replaceChildren()
  }
}
