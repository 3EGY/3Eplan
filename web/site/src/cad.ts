// Drawings opened from DXF, PDF or pictures (ThreeEPlan/Core/Drawing): the core edits them, the page draws them
import { signal } from '@preact/signals'
import { call } from './core'
import { appVersion, dateTimeText, tr } from './i18n'
import type { OpeningFill, Shape, Stair, Vec2 } from './model'
import { add, len, mul, now, sub, v2 } from './model'
import type { Stamp } from './pdf'
import { uiFont } from './shapes'
import * as store from './store'
import type { StoredDrawing } from './store'

export type EntityKind = 'line' | 'polyline' | 'arc' | 'circle' | 'text'
export interface Entity { kind: EntityKind; layer: string; points: number[]; closed?: boolean; arc?: number[]; text?: string; size?: number[] }
export interface CADLayer { id: string; aci: number; visible: boolean }
export type Role = 'hidden' | 'lines' | 'walls' | 'columns' | 'doors' | 'windows' | 'stairs' | 'furniture' | 'slab'
export interface Layer3D { role: Role; height: number; thickness: number; base: number; color?: number[]; solid: boolean; pairGap: number
  /** How solid it looks (missing: windows see-through, the rest solid) */
  opacity?: number
  /** Windows: what closes the wall over and under them, and the wall layer it is like (missing: the nearest wall's) */
  above?: OpeningFill; below?: OpeningFill; aboveLayer?: string; belowLayer?: string
}
export interface Drawing {
  id: string; name: string; source: 'dxf' | 'pdf' | 'scan' | 'image'; originalFile?: string; createdAt: string; updatedAt: string
  metresPerUnit?: number; scaleSource?: 'fileUnits' | 'guessed' | 'paperScale' | 'calibrated'; paperScale?: number
  layers: CADLayer[]; entities: Entity[]; detail?: string; underlayFile?: string; underlayRect?: number[]; layers3D?: Record<string, Layer3D>
  /** Missing: found in the lines each time */
  stairs?: Stair[]
}
export interface Look { id: string; color: string; settings: Layer3D }
export interface Opened { drawing: Drawing; scaleText: string; bounds?: number[]; looks: Look[] }
export interface Answer { drawing: Opened; chosen: number[] }
/** The drawing's stairs (lengths in drawing units), how each is drawn, and the wall layers it has */
export interface Stairs { metresPerUnit: number; found: boolean; stairs: Stair[]; symbols: { id: string; shapes: Shape[] }[]; walls: string[] }
export interface Detail { title: string; value: string }

// MARK: - Geometry

export function vertices(e: Entity): Vec2[] {
  const out: Vec2[] = []
  for (let i = 0; i + 1 < e.points.length; i += 2) out.push(v2(e.points[i], e.points[i + 1]))
  return out
}

/** Points along an arc or a circle */
export function arcPoints(e: Entity): Vec2[] {
  const a = e.arc
  if (!a || a.length < 5) return []
  const start = e.kind === 'circle' ? 0 : a[3]
  let sweep = e.kind === 'circle' ? 360 : a[4] - a[3]
  while (sweep <= 0) sweep += 360
  const steps = Math.max(4, Math.min(96, Math.ceil(sweep / 7.5)))
  const out: Vec2[] = []
  for (let k = 0; k <= steps; k++) {
    const t = ((start + (sweep * k) / steps) * Math.PI) / 180
    out.push(v2(a[0] + a[2] * Math.cos(t), a[1] + a[2] * Math.sin(t)))
  }
  return out
}

export const outline = (e: Entity) => (e.kind === 'arc' || e.kind === 'circle' ? arcPoints(e) : vertices(e))

/** Where measuring and drawing snap to: ends and corners, arc ends and centres, and (for drawing) middles */
export function snapPoints(d: Drawing, middles: boolean, excluding?: Set<number>): Vec2[] {
  const shown = new Set(d.layers.filter((l) => l.visible).map((l) => l.id)), out: Vec2[] = []
  d.entities.forEach((e, i) => {
    if (!shown.has(e.layer) || excluding?.has(i)) return
    if (e.kind === 'line' || e.kind === 'polyline') {
      const v = vertices(e)
      out.push(...v)
      if (middles) {
        for (let k = 0; k + 1 < v.length; k++) out.push(mul(add(v[k], v[k + 1]), 0.5))
        if (e.closed && v.length > 2) out.push(mul(add(v[v.length - 1], v[0]), 0.5))
      }
    } else if (e.arc) {
      const c = v2(e.arc[0], e.arc[1]), r = e.arc[2]
      out.push(c)
      if (e.kind === 'arc') {
        const p = arcPoints(e)
        if (p.length) out.push(p[0], p[p.length - 1])
      } else if (middles) out.push(v2(c.x + r, c.y), v2(c.x - r, c.y), v2(c.x, c.y + r), v2(c.x, c.y - r))
    } else if (middles && e.points.length >= 2) out.push(v2(e.points[0], e.points[1]))
  })
  return out
}

export function snap(p: Vec2, points: Vec2[], radius: number): Vec2 | null {
  let best: Vec2 | null = null, distance = radius
  for (const c of points) {
    const d = Math.hypot(c.x - p.x, c.y - p.y)
    if (d <= distance) {
      distance = d
      best = c
    }
  }
  return best
}

export const ortho = (p: Vec2, from: Vec2) => (Math.abs(p.x - from.x) >= Math.abs(p.y - from.y) ? v2(p.x, from.y) : v2(from.x, p.y))

export function boxOf(entities: Entity[]): { min: Vec2; max: Vec2 } | null {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity
  for (const e of entities) {
    for (const p of outline(e)) {
      x0 = Math.min(x0, p.x); y0 = Math.min(y0, p.y); x1 = Math.max(x1, p.x); y1 = Math.max(y1, p.y)
    }
  }
  return x0 <= x1 ? { min: v2(x0, y0), max: v2(x1, y1) } : null
}

export const pathLength = (pts: Vec2[]) => pts.slice(1).reduce((s, p, i) => s + len(sub(p, pts[i])), 0)
export const polygonArea = (pts: Vec2[]) => Math.abs(pts.reduce((s, a, i) => { const b = pts[(i + 1) % pts.length]; return s + a.x * b.y - b.x * a.y }, 0)) / 2

export const lineCount = (d: Drawing) => d.entities.filter((e) => e.kind !== 'text').length
export function summary(o: Opened): string {
  const d = o.drawing, lines = lineCount(d), texts = d.entities.length - lines
  return [
    tr(`${lines} lines`, `${lines} خط`),
    texts > 0 && tr(`${texts} texts`, `${texts} نص`),
    d.layers.length > 1 && tr(`${d.layers.length} layers`, `${d.layers.length} طبقة`),
    o.scaleText,
  ].filter(Boolean).join(' · ')
}

export const standard3D = (role: Role): Layer3D => ({
  hidden: { role, height: 0, thickness: 0.02, base: 0, solid: false, pairGap: 0 },
  lines: { role, height: 0, thickness: 0.02, base: 0, solid: false, pairGap: 0 },
  walls: { role, height: 3, thickness: 0.05, base: 0, solid: false, pairGap: 0.45 },
  columns: { role, height: 3, thickness: 0.3, base: 0, solid: true, pairGap: 0 },
  doors: { role, height: 2.1, thickness: 0.05, base: 0, solid: false, pairGap: 0 },
  windows: { role, height: 1.2, thickness: 0.05, base: 0.9, solid: false, pairGap: 0 },
  stairs: { role, height: 0, thickness: 0.02, base: 0, solid: false, pairGap: 0 },
  furniture: { role, height: 0.8, thickness: 0.05, base: 0, solid: true, pairGap: 0 },
  slab: { role, height: 0, thickness: 0.15, base: 0, solid: true, pairGap: 0 },
} as Record<Role, Layer3D>)[role]

export const roleIcon: Record<Role, string> = {
  hidden: 'eyeOff', lines: 'draw', walls: 'panel', columns: 'building', doors: 'door', windows: 'window', stairs: 'stairs', furniture: 'sofa', slab: 'layers',
}
const roleColors: Record<Role, string> = {
  hidden: '#404040', lines: '#404040', walls: '#ebebe6', columns: '#c2c2cc', doors: '#9e6e42', windows: '#8cbfeb', stairs: '#ccbda3', furniture: '#599980', slab: '#ccc7bd',
}
export const shownOpacity = (l: Layer3D) => l.opacity ?? (l.role === 'windows' ? 0.35 : 1)
export const hexOf = (c: number[]) => '#' + c.slice(0, 3).map((v) => Math.round(Math.min(1, Math.max(0, v)) * 255).toString(16).padStart(2, '0')).join('')
export const rgbOf = (hex: string) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
export const lookColor = (l: Look) => (l.settings.color ? hexOf(l.settings.color) : l.settings.role === 'lines' ? l.color : roleColors[l.settings.role])

// MARK: - What exported files carry

export function stampFor(d: Drawing): Stamp {
  const two = (n: number) => String(n).padStart(2, '0')
  const time = (iso: string) => {
    const t = new Date(iso)
    return Number.isNaN(+t) ? dateTimeText(iso) : `${t.getFullYear()}-${two(t.getMonth() + 1)}-${two(t.getDate())} ${two(t.getHours())}:${two(t.getMinutes())}`
  }
  const created = time(d.createdAt), exported = time(now())
  return {
    line: `3Eplan · ${d.name} · ` + tr('exported ', 'تاريخ التصدير ') + exported, app: `3Eplan ${appVersion}`, project: d.name, created, exported,
    createdLine: tr('Created: ', 'تاريخ الإنشاء: ') + created, exportLine: tr('Exported from 3Eplan: ', 'تم التصدير من 3Eplan: ') + exported,
    // eslint-disable-next-line no-control-regex
    fileBase: d.name.replace(/[/\\:*?"<>|\u0000-\u001f]/g, '-').trim().replace(/^\.+|\.+$/g, '').slice(0, 120).trim() || '3Eplan',
  }
}

export function shapesOf(d: Drawing): Record<string, Shape[]> {
  const out: Record<string, Shape[]> = {}
  for (const e of d.entities) {
    const list = (out[e.layer] ??= [])
    if (e.kind === 'line') list.push(['l', ...e.points])
    else if (e.kind === 'polyline') list.push(['p', e.closed ? 1 : 0, 0, ...e.points])
    else if (e.kind === 'circle' && e.arc) list.push(['c', e.arc[0], e.arc[1], e.arc[2], 0])
    else if (e.kind === 'arc' && e.arc) list.push(['a', ...e.arc.slice(0, 5)])
    else if (e.kind === 'text' && e.text) list.push(['t', e.text, e.points[0], e.points[1], e.size?.[0] ?? 1, e.size?.[1] ?? 0, -1])
  }
  return out
}

// MARK: - Drawing on a canvas

/** Points on the screen per drawing unit, and the drawing point in the middle of the screen */
export interface View { s: number; x: number; y: number }
export const toScreen = (v: View, w: number, h: number, p: Vec2): Vec2 => v2(w / 2 + (p.x - v.x) * v.s, h / 2 - (p.y - v.y) * v.s)
export const toDrawing = (v: View, w: number, h: number, p: Vec2): Vec2 => v2(v.x + (p.x - w / 2) / v.s, v.y - (p.y - h / 2) / v.s)
export function fitView(bounds: number[] | undefined, w: number, h: number, margin = 24): View {
  const [x0, y0, x1, y1] = bounds ?? [0, 0, 1, 1]
  const bw = Math.max(x1 - x0, 1e-9), bh = Math.max(y1 - y0, 1e-9)
  return { s: Math.max(1e-9, Math.min((w - 2 * margin) / bw, (h - 2 * margin) / bh)), x: (x0 + x1) / 2, y: (y0 + y1) / 2 }
}

/** The lines of each layer as one path, near the origin so far-away coordinates stay sharp */
export interface Paths { x: number; y: number; layers: Map<string, Path2D>; texts: Entity[] }

function trace(path: Path2D, e: Entity, x: number, y: number) {
  if (e.kind === 'arc' || e.kind === 'circle') {
    const a = e.arc
    if (!a) return
    const from = e.kind === 'circle' ? 0 : (a[3] * Math.PI) / 180, to = e.kind === 'circle' ? Math.PI * 2 : (a[4] * Math.PI) / 180
    path.moveTo(a[0] - x + a[2] * Math.cos(from), a[1] - y + a[2] * Math.sin(from))
    path.arc(a[0] - x, a[1] - y, Math.abs(a[2]), from, to)
    return
  }
  const p = e.points
  if (p.length < 4) return
  path.moveTo(p[0] - x, p[1] - y)
  for (let i = 2; i + 1 < p.length; i += 2) path.lineTo(p[i] - x, p[i + 1] - y)
  if (e.closed) path.closePath()
}

export function buildPaths(o: Opened): Paths {
  const x = o.bounds?.[0] ?? 0, y = o.bounds?.[1] ?? 0
  const layers = new Map<string, Path2D>(), texts: Entity[] = []
  for (const e of o.drawing.entities) {
    if (e.kind === 'text') {
      texts.push(e)
      continue
    }
    let path = layers.get(e.layer)
    if (!path) layers.set(e.layer, (path = new Path2D()))
    trace(path, e, x, y)
  }
  return { x, y, layers, texts }
}

export function chosenPath(o: Opened, paths: Paths, chosen: Iterable<number>): Path2D {
  const path = new Path2D()
  for (const i of chosen) {
    const e = o.drawing.entities[i]
    if (!e) continue
    if (e.kind === 'text') {
      const h = e.size?.[0] ?? 1
      path.rect(e.points[0] - paths.x, e.points[1] - paths.y, h * 0.6 * Math.max(1, e.text?.length ?? 1), h)
    } else trace(path, e, paths.x, paths.y)
  }
  return path
}

/** Sets the canvas so a path is drawn in drawing units */
export function enter(ctx: CanvasRenderingContext2D, dpr: number, w: number, h: number, v: View, paths: Paths, dx = 0, dy = 0) {
  ctx.setTransform(dpr * v.s, 0, 0, -dpr * v.s, dpr * (w / 2 + (paths.x + dx - v.x) * v.s), dpr * (h / 2 - (paths.y + dy - v.y) * v.s))
}

export function drawDrawing(ctx: CanvasRenderingContext2D, dpr: number, w: number, h: number, v: View, o: Opened, paths: Paths, options: { underlay?: CanvasImageSource | null; opacity?: number; lineWidth?: number } = {}) {
  const d = o.drawing, colors = new Map(o.looks.map((l) => [l.id, l.color]))
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
  const r = d.underlayRect
  if (options.underlay && options.opacity && r?.length === 4) {
    const a = toScreen(v, w, h, v2(r[0], r[1] + r[3]))
    ctx.globalAlpha = options.opacity
    ctx.drawImage(options.underlay, a.x, a.y, r[2] * v.s, r[3] * v.s)
    ctx.globalAlpha = 1
  }
  enter(ctx, dpr, w, h, v, paths)
  ctx.lineWidth = (options.lineWidth ?? 1.2) / v.s
  ctx.lineCap = 'round'
  ctx.lineJoin = 'round'
  const shown = new Set<string>()
  for (const l of d.layers) {
    if (!l.visible) continue
    shown.add(l.id)
    const path = paths.layers.get(l.id)
    if (!path) continue
    ctx.strokeStyle = colors.get(l.id) ?? '#000'
    ctx.stroke(path)
  }
  ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
  ctx.direction = 'ltr'
  let drawn = 0
  for (const e of paths.texts) {
    if (drawn >= 800 || !e.text || !shown.has(e.layer)) continue
    const size = (e.size?.[0] ?? 0) * v.s
    if (size < 4 || size > 500) continue
    const p = toScreen(v, w, h, v2(e.points[0], e.points[1]))
    if (p.x < -500 || p.y < -120 || p.x > w + 120 || p.y > h + 120) continue
    ctx.save()
    ctx.translate(p.x, p.y)
    ctx.rotate((-(e.size?.[1] ?? 0) * Math.PI) / 180)
    ctx.font = `${size}px ${uiFont}`
    ctx.textAlign = 'left'
    ctx.textBaseline = 'alphabetic'
    ctx.fillStyle = colors.get(e.layer) ?? '#000'
    ctx.fillText(e.text, 0, 0)
    ctx.restore()
    drawn++
  }
}

/** A small picture of a drawing's lines on white, as a data URL */
export function pictureOf(d: Drawing, w: number, h: number, underlay?: CanvasImageSource | null): string {
  const o = call<Answer>('drawing.open', { drawing: d }).drawing
  leaveCore()
  const canvas = document.createElement('canvas'), dpr = 2
  canvas.width = w * dpr
  canvas.height = h * dpr
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#fff'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  drawDrawing(ctx, dpr, w, h, fitView(o.bounds, w, h, 4), o, buildPaths(o), { underlay, opacity: 0.45, lineWidth: 0.8 })
  return canvas.toDataURL('image/png')
}

// MARK: - The open drawing

export interface EditArgs {
  chosen?: number[]; x?: number; y?: number; x2?: number; y2?: number; value?: number; layer?: string; crossing?: boolean
  points?: Vec2[]; entity?: Entity; entities?: Entity[]; stairs?: Stair[]; to?: string; remove?: boolean; text?: string
}

/** The drawing the core is working on: one at a time, so a file being opened can take its place */
let inCore: Drawing | null = null
export const leaveCore = () => { inCore = null }

/** The drawing open on the page and in the core, with undo and saving */
export class DrawingDoc {
  /** Goes up with every change */
  rev = signal(0)
  open!: Opened
  paths!: Paths
  private undoList: Drawing[] = []
  private redoList: Drawing[] = []
  private timer = 0
  private snapCache = new Map<string, Vec2[]>()
  private stairCache: Stairs | null = null

  constructor(public stored: StoredDrawing, public underlay: ImageBitmap | null) {
    this.show(call<Answer>('drawing.open', { drawing: stored.drawing }).drawing)
  }

  get d() { return this.open.drawing }
  get canUndo() { return this.undoList.length > 0 }
  get canRedo() { return this.redoList.length > 0 }
  color(layer: string) { return this.open.looks.find((l) => l.id === layer)?.color ?? '#000' }
  snaps(middles: boolean): Vec2[] {
    const key = String(middles)
    let list = this.snapCache.get(key)
    if (!list) this.snapCache.set(key, (list = snapPoints(this.d, middles)))
    return list
  }

  private show(o: Opened) {
    this.open = o
    inCore = o.drawing
    this.paths = buildPaths(o)
    this.snapCache.clear()
    this.stairCache = null
    this.rev.value++
  }

  /** A change the page makes itself (a name, a layer shown or hidden, the scale…) */
  set(d: Drawing, record = false) {
    if (record) this.remember()
    this.show(call<Answer>('drawing.open', { drawing: d }).drawing)
    this.save()
  }

  /** A change made by the core; answers with what is chosen after it */
  edit(op: string, args: EditArgs = {}, record = true): number[] {
    const out = this.ask<Answer>({ op, ...args })
    if (record) this.remember()
    this.show(out.drawing)
    this.save()
    return out.chosen
  }

  private ask<T>(question: { op?: string } & EditArgs, name = 'drawing.edit'): T {
    if (inCore !== this.d) {
      call('drawing.open', { drawing: this.d })
      inCore = this.d
    }
    try {
      return call<T>(name, question)
    } catch (e) {
      inCore = null
      throw e
    }
  }

  /** The drawing's stairs: the ones found in its lines until the user changes them */
  stairs(): Stairs {
    return (this.stairCache ??= this.ask<Stairs>({}, 'drawing.stairs'))
  }

  /** Everything known about the chosen parts */
  details(chosen: number[]): Detail[] {
    return this.ask<Detail[]>({ chosen }, 'drawing.details')
  }

  pick(p: Vec2, radius: number): number | null {
    const out = this.ask<{ index?: number | null }>({ op: 'pick', x: p.x, y: p.y, value: radius })
    return out.index ?? null
  }

  select(a: Vec2, b: Vec2, crossing: boolean): number[] {
    return this.ask<number[]>({ op: 'select', x: a.x, y: a.y, x2: b.x, y2: b.y, crossing })
  }

  remember(d = this.d) {
    this.undoList.push(d)
    if (this.undoList.length > 60) this.undoList.shift()
    this.redoList = []
  }

  undo() {
    const last = this.undoList.pop()
    if (!last) return
    this.redoList.push(this.d)
    this.set(last)
  }

  redo() {
    const next = this.redoList.pop()
    if (!next) return
    this.undoList.push(this.d)
    this.set(next)
  }

  private save() {
    clearTimeout(this.timer)
    this.timer = window.setTimeout(() => void this.saveNow(), 700)
  }

  async saveNow() {
    if (!this.timer) return
    clearTimeout(this.timer)
    this.timer = 0
    const updatedAt = now()
    this.stored = { ...this.stored, name: this.d.name, updatedAt, drawing: { ...this.d, updatedAt } }
    await store.putDrawing(this.stored)
  }
}
