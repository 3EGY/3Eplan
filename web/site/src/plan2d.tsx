// The dimensioned floor plan (as FloorPlanRenderer and TradeDrawing in the app) with pan, zoom and taps
import { useEffect, useRef } from 'preact/hooks'
import { call, catalog, itemType, layerTrade, tradeInfo } from './core'
import { area, columnTitle, isArabic, L, mm, openingTitle } from './i18n'
import type { Column, Design, Fixture, Item, Plan, Shape, Vec2, Wall } from './model'
import { add, centroid, dot, leftDirection, mul, norm, openingLayer, perp, planBounds, planLayer, pointInPolygon, segmentDistance, sub, totalArea, v2, wallDirection } from './model'
import { renderShapes, shapeBounds, uiFont } from './shapes'
import type { Session } from './state'

export interface Layout {
  s: number
  k: number
  pt: (p: Vec2) => Vec2
  plan: (x: number, y: number) => Vec2
}

const makeLayout = (s: number, ox: number, oy: number, k: number): Layout => ({
  s, k,
  pt: (p) => ({ x: ox + p.x * s, y: oy - p.y * s }),
  plan: (x, y) => ({ x: (x - ox) / s, y: (oy - y) / s }),
})

/** The whole plan in a rectangle */
export function fitLayout(plan: Plan, width: number, height: number, k: number, margin: number, top: number): Layout {
  const b = planBounds(plan)
  const bw = Math.max(b.max.x - b.min.x, 0.5), bh = Math.max(b.max.y - b.min.y, 0.5)
  const aw = width - 2 * margin, ah = height - top - 2 * margin
  const s = Math.max(1, Math.min(aw / bw, ah / bh))
  return makeLayout(s, margin + (aw - bw * s) / 2 - b.min.x * s, top + margin + (ah - bh * s) / 2 + b.max.y * s, k)
}

const selectColor = '#f08a00'

export interface Selection { wall?: string; opening?: string; column?: string; item?: string; route?: string; stair?: string; object?: string }
export interface PlanOptions {
  highlightRoom?: string | null
  selection?: Selection
  /** Draw the elements and runs; `focus` fades the other trades */
  trades?: boolean
  focus?: string | null
  layers?: Set<string>
  /** Layers of the project not shown, and the elements and runs on them */
  hidden?: Set<string>
  hiddenIds?: Set<string>
  finishes?: boolean
  draft?: Vec2[]
  draftColor?: string
  points?: Vec2[]
  grid?: number
}

interface TextStyle { size: number; weight?: number; color: string; angle?: number; align?: CanvasTextAlign; back?: string }

export function text(ctx: CanvasRenderingContext2D, s: string, x: number, y: number, o: TextStyle) {
  ctx.save()
  ctx.translate(x, y)
  if (o.angle) ctx.rotate(o.angle)
  ctx.font = `${o.weight ?? 400} ${o.size}px ${uiFont}`
  ctx.textAlign = o.align ?? 'center'
  ctx.textBaseline = 'middle'
  if (o.back) {
    const w = ctx.measureText(s).width
    const left = o.align === 'left' ? 0 : o.align === 'right' ? -w : -w / 2
    ctx.fillStyle = o.back
    ctx.beginPath()
    ctx.roundRect(left - 3, -o.size * 0.62 - 1, w + 6, o.size * 1.24 + 2, 3)
    ctx.fill()
  }
  ctx.fillStyle = o.color
  ctx.fillText(s, 0, 0)
  ctx.restore()
}

function readable(a: Vec2, b: Vec2) {
  let t = Math.atan2(b.y - a.y, b.x - a.x)
  if (t > Math.PI / 2) t -= Math.PI
  if (t <= -Math.PI / 2) t += Math.PI
  return t
}

export function columnCorners(c: Column, grow = 0): Vec2[] {
  const u = v2(Math.cos(c.yaw), Math.sin(c.yaw)), v = v2(-u.y, u.x)
  const w = c.width / 2 + grow, d = c.depth / 2 + grow
  const at = (a: number, b: number) => add(c.center, add(mul(u, a), mul(v, b)))
  return [at(-w, -d), at(w, -d), at(w, d), at(-w, d)]
}

export interface StairShapes { id: string; shapes: Shape[] }

export function fixtureCorners(f: Fixture): Vec2[] {
  const u = v2(Math.cos(f.yaw), Math.sin(f.yaw)), v = perp(u), w = f.size.x / 2, d = f.size.y / 2
  const at = (a: number, b: number) => add(f.center, add(mul(u, a), mul(v, b)))
  return [at(-w, -d), at(w, -d), at(w, d), at(-w, d)]
}

export function drawPlan(ctx: CanvasRenderingContext2D, plan: Plan, layout: Layout, width: number, height: number, o: PlanOptions, stairs: StairShapes[] = []) {
  const { k, s, pt } = layout
  const sel = o.selection ?? {}
  const shown = (layer: string) => !o.hidden?.has(layer)
  const walls = new Map(plan.walls.map((w) => [w.id, w]))
  const line = (a: Vec2, b: Vec2, color: string, w: number) => {
    ctx.strokeStyle = color
    ctx.lineWidth = w
    ctx.beginPath()
    ctx.moveTo(a.x, a.y)
    ctx.lineTo(b.x, b.y)
    ctx.stroke()
  }
  const trace = (pts: Vec2[]) => {
    ctx.beginPath()
    pts.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)))
    ctx.closePath()
  }
  ctx.save()
  // Rooms
  for (const r of plan.rooms) {
    if (r.floorPolygon.length < 3 || (!shown(planLayer.floor) && r.id !== o.highlightRoom)) continue
    trace(r.floorPolygon.map(pt))
    ctx.fillStyle = r.id === o.highlightRoom ? '#e0f0ff' : '#f6f6f6'
    ctx.fill()
  }
  if (o.grid) drawGrid(ctx, plan, layout, o.grid)
  // Stairs, under the walls
  if (shown(planLayer.stair)) for (const st of stairs) renderShapes(ctx, st.shapes, (x, y) => pt({ x, y }), { color: st.id === sel.stair ? selectColor : '#7a6a52', width: (st.id === sel.stair ? 2 : 1) * k, scale: s })
  // Objects the scanner saw
  if (shown(planLayer.object)) for (const f of plan.fixtures) {
    trace(fixtureCorners(f).map(pt))
    ctx.setLineDash([4 * k, 3 * k])
    ctx.strokeStyle = f.id === sel.object ? selectColor : '#8f8a78'
    ctx.lineWidth = (f.id === sel.object ? 2 : 1) * k
    ctx.stroke()
    ctx.setLineDash([])
    const c = pt(f.center)
    text(ctx, f.name, c.x, c.y, { size: 8.5 * k, color: '#6f6a5a' })
  }
  // Walls
  ctx.lineCap = 'square'
  if (shown(planLayer.wall)) for (const w of plan.walls) {
    const off = mul(w.outward, w.thickness / 2)
    line(pt(add(w.start, off)), pt(add(w.end, off)), w.id === sel.wall ? selectColor : '#262626', Math.max(w.thickness * s, 3 * k))
  }
  // Columns
  const inside = plan.rooms[0] ? centroid(plan.rooms[0].floorPolygon) : null
  if (shown(planLayer.column)) for (const c of plan.columns) {
    const chosen = c.id === sel.column
    const pts = columnCorners(c).map(pt)
    trace(pts)
    if (!c.wallIds.length) {
      ctx.fillStyle = chosen ? selectColor : '#262626'
      ctx.fill()
    } else {
      ctx.save()
      ctx.clip()
      const xs = pts.map((p) => p.x), ys = pts.map((p) => p.y)
      const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys)
      for (let x = x0 - (y1 - y0); x < x1; x += 5 * k) line(v2(x, y1), v2(x + y1 - y0, y0), chosen ? selectColor : '#595959', k)
      ctx.restore()
    }
    if (chosen) {
      trace(pts)
      ctx.strokeStyle = selectColor
      ctx.lineWidth = 2 * k
      ctx.stroke()
    }
    const c0 = pt(c.center), c1 = inside ? pt(inside) : c0
    const d = norm(sub(c1, c0)), reach = (Math.max(c.width, c.depth) * s) / 2 + 12 * k
    text(ctx, columnTitle(c), c0.x + d.x * reach, c0.y + d.y * reach,
      { size: 9 * k, weight: chosen ? 700 : 500, color: chosen ? selectColor : '#5856d6', back: 'rgba(255,255,255,.85)' })
  }
  // Doors and windows
  for (const op of plan.openings) {
    const w = walls.get(op.wallId)
    if (!w || !shown(openingLayer(op.kind))) continue
    const dir = wallDirection(w), t = w.thickness
    const p0 = add(w.start, mul(dir, op.centerOffset - op.width / 2)), p1 = add(w.start, mul(dir, op.centerOffset + op.width / 2))
    const chosen = op.id === sel.opening
    const doorColor = chosen ? selectColor : '#2e8c57', windowColor = chosen ? selectColor : '#0a7aff'
    const off = mul(w.outward, t / 2)
    ctx.lineCap = 'butt'
    line(pt(add(p0, off)), pt(add(p1, off)), '#fff', Math.max(t * s, 3 * k) + 2 * k)
    /** Along the opening from a to b (0…1), at depth f across the wall (0 room side, 1 outside) */
    const across = (a: number, b: number, f: number, color: string, lw: number) => {
      const shift = mul(w.outward, t * f), d = sub(p1, p0)
      line(pt(add(add(p0, mul(d, a)), shift)), pt(add(add(p0, mul(d, b)), shift)), color, lw)
    }
    const left = leftDirection(w), center = mul(add(p0, p1), 0.5), hingeLeft = (op.hinge ?? 'left') === 'left', half = op.width / 2
    const toHinge = mul(left, hingeLeft ? half : -half)
    if (op.kind === 'door' && op.style === 'slidingDoor') {
      across(0, 0.55, 0.3, doorColor, 2.2 * k)
      across(0.45, 1, 0.7, doorColor, 2.2 * k)
    } else if (op.kind === 'door' && op.style === 'foldingDoor') {
      const hinge = add(center, toHinge), along = mul(left, hingeLeft ? -1 : 1)
      ctx.beginPath()
      for (let i = 0; i <= 4; i++) {
        const q = pt(sub(add(hinge, mul(along, (op.width * 0.5 * i) / 4)), mul(w.outward, i % 2 ? op.width * 0.12 : 0)))
        if (i) ctx.lineTo(q.x, q.y)
        else ctx.moveTo(q.x, q.y)
      }
      ctx.strokeStyle = doorColor
      ctx.lineWidth = 1.5 * k
      ctx.stroke()
    } else if (op.kind === 'door') {
      const out = op.opensOutward ?? false, face = out ? mul(w.outward, t) : v2(0, 0)
      const hp = add(add(center, toHinge), face), fp = add(sub(center, toHinge), face)
      const hinge = pt(hp), leaf = pt(add(hp, mul(w.outward, out ? op.width : -op.width))), closed = pt(fp)
      line(hinge, leaf, doorColor, 1.5 * k)
      const a0 = Math.atan2(leaf.y - hinge.y, leaf.x - hinge.x), a1 = Math.atan2(closed.y - hinge.y, closed.x - hinge.x)
      let delta = a1 - a0
      while (delta > Math.PI) delta -= 2 * Math.PI
      while (delta < -Math.PI) delta += 2 * Math.PI
      ctx.beginPath()
      ctx.arc(hinge.x, hinge.y, op.width * s, a0, a0 + delta, delta < 0)
      ctx.lineWidth = k
      ctx.stroke()
    } else if (op.kind === 'window' && op.style === 'slidingWindow') {
      across(0, 1, 0, windowColor, k)
      across(0, 1, 1, windowColor, k)
      across(0, 0.55, 0.35, windowColor, 2 * k)
      across(0.45, 1, 0.65, windowColor, 2 * k)
    } else if (op.kind === 'window' && op.style === 'fixedWindow') {
      across(0, 1, 0, windowColor, k)
      across(0, 1, 1, windowColor, k)
      across(0, 1, 0.5, windowColor, 2.4 * k)
    } else if (op.kind === 'window') {
      for (const f of [0, 0.5, 1]) across(0, 1, f, windowColor, 1.2 * k)
    } else {
      ctx.setLineDash([3 * k, 3 * k])
      across(0, 1, 0.5, chosen ? selectColor : 'gray', k)
      ctx.setLineDash([])
    }
    const m = pt(center), name = openingTitle(op)
    const label = op.kind === 'window' ? L('%@ %@ H %@ sill %@', name, mm(op.width), mm(op.height), mm(op.sillHeight)) : `${name} ${mm(op.width)}`
    text(ctx, label, m.x - w.outward.x * 14 * k, m.y + w.outward.y * 14 * k,
      { size: 9 * k, weight: chosen ? 700 : 400, color: op.kind === 'door' ? doorColor : windowColor, angle: readable(pt(p0), pt(p1)), back: 'rgba(255,255,255,.8)' })
  }
  // Wall lengths, outside
  const dim = '#1a59bf'
  if (shown(planLayer.dimension)) for (const w of plan.walls) {
    const ox = w.outward.x, oy = -w.outward.y, gap = Math.max(w.thickness * s, 3 * k) + 16 * k
    const a = pt(w.start), c = pt(w.end), la = v2(a.x + ox * gap, a.y + oy * gap), lc = v2(c.x + ox * gap, c.y + oy * gap)
    line(la, lc, dim, 0.8 * k)
    for (const p of [la, lc]) line(v2(p.x - ox * 5 * k, p.y - oy * 5 * k), v2(p.x + ox * 5 * k, p.y + oy * 5 * k), dim, 0.8 * k)
    const space = Math.hypot(lc.x - la.x, lc.y - la.y) + 12 * k
    if (w.length < 0.3) continue
    const length = mm(w.length), measured = w.measuredLength ? L(' (measured %@)', mm(w.measuredLength)) : ''
    const roomHeight = Math.max(0, ...w.roomIds.map((id) => plan.rooms.find((r) => r.id === id)?.height ?? 0))
    const height = roomHeight > 0 && Math.abs(w.height - roomHeight) > 0.03 ? L(' H %@', mm(w.height)) : ''
    const options: [string, number][] = [[length + measured + height, 11], [length + measured, 11], [length, 11], [length, 8]]
    const fits = options.find(([t, z]) => {
      ctx.font = `500 ${z * k}px ${uiFont}`
      return ctx.measureText(t).width <= space
    }) ?? (w.length >= 0.6 ? options[3] : null)
    if (fits) text(ctx, fits[0], (la.x + lc.x) / 2, (la.y + lc.y) / 2, { size: fits[1] * k, weight: 500, color: dim, angle: readable(la, lc), back: '#fff' })
  }
  // Rooms' names and areas
  if (shown(planLayer.roomText)) for (const r of plan.rooms) {
    if (r.floorPolygon.length < 3) continue
    const c = pt(centroid(r.floorPolygon))
    text(ctx, r.name, c.x, c.y - 9 * k, { size: 16 * k, weight: 600, color: '#000' })
    text(ctx, L('%@ m² · Height %@', area(r.area), mm(r.height)), c.x, c.y + 11 * k, { size: 10 * k, color: '#555' })
  }
  // Where photos were taken from
  if (o.hidden && shown(planLayer.photo)) for (const p of plan.sitePhotos) {
    const a = pt(p.cameraPosition), way = Math.atan2(-p.cameraDirection.y, p.cameraDirection.x)
    ctx.fillStyle = 'rgba(137,68,171,.25)'
    ctx.beginPath()
    ctx.moveTo(a.x, a.y)
    ctx.arc(a.x, a.y, 18 * k, way - 0.45, way + 0.45)
    ctx.fill()
    ctx.fillStyle = '#8944ab'
    ctx.beginPath()
    ctx.arc(a.x, a.y, 5 * k, 0, Math.PI * 2)
    ctx.fill()
  }
  // Notes and measurements
  if (shown(planLayer.note)) for (const n of plan.annotations) {
    const a = pt(n.position)
    if (n.kind === 'note') {
      ctx.fillStyle = '#0a7aff'
      ctx.beginPath()
      ctx.arc(a.x, a.y, 9 * k, 0, Math.PI * 2)
      ctx.fill()
      text(ctx, String(n.number), a.x, a.y, { size: 10 * k, weight: 700, color: '#fff' })
    } else if (n.endPosition) {
      const b = pt(n.endPosition)
      ctx.setLineDash([5 * k, 3 * k])
      line(a, b, '#f08a00', 1.2 * k)
      ctx.setLineDash([])
      text(ctx, '↔ ' + mm(n.distance ?? 0), (a.x + b.x) / 2, (a.y + b.y) / 2, { size: 10 * k, weight: 500, color: '#d97700', angle: readable(a, b), back: '#fff' })
    }
  }
  // One metre
  const by = height - 22 * k, bx = width - 26 * k - s
  line(v2(bx, by), v2(bx + s, by), '#000', 2 * k)
  text(ctx, isArabic ? '1 م' : '1 m', bx + s / 2, by - 9 * k, { size: 10 * k, color: '#000' })
  ctx.restore()
}

export function drawTitle(ctx: CanvasRenderingContext2D, plan: Plan, name: string, k: number, margin: number, width: number) {
  const x = isArabic ? width - margin : margin, align: CanvasTextAlign = isArabic ? 'right' : 'left'
  ctx.save()
  ctx.direction = isArabic ? 'rtl' : 'ltr'
  text(ctx, name, x, 26 * k, { size: 22 * k, weight: 600, color: '#000', align })
  const date = new Date().toISOString().slice(0, 10)
  text(ctx, L('Rooms: %lld · Total area %@ m² · Dimensions in mm · %@', plan.rooms.length, area(totalArea(plan)), date), x, 50 * k, { size: 12.5 * k, color: '#555', align })
  ctx.restore()
}

function drawGrid(ctx: CanvasRenderingContext2D, plan: Plan, l: Layout, step: number) {
  const b = planBounds(plan)
  const nx = (b.max.x - b.min.x) / step, ny = (b.max.y - b.min.y) / step
  if (l.s * step < 6 || nx > 250 || ny > 250) return
  ctx.strokeStyle = 'rgba(142,142,147,.25)'
  ctx.lineWidth = 0.5
  ctx.beginPath()
  const seg = (a: Vec2, c: Vec2) => {
    const p = l.pt(a), q = l.pt(c)
    ctx.moveTo(p.x, p.y)
    ctx.lineTo(q.x, q.y)
  }
  for (let x = Math.ceil(b.min.x / step) * step; x <= b.max.x + 1e-8; x += step) seg(v2(x, b.min.y), v2(x, b.max.y))
  for (let y = Math.ceil(b.min.y / step) * step; y <= b.max.y + 1e-8; y += step) seg(v2(b.min.x, y), v2(b.max.x, y))
  ctx.stroke()
}

// MARK: - Elements and runs

interface SymbolData { id: string; color: string; scaled: boolean; shapes: Shape[] }
interface RunData { id: string; layer: string; color: string; shapes: Shape[] }
export interface OverlayData { key: string; symbols: Map<string, SymbolData>; runs: RunData[] }

/** The symbols and runs at a zoom; the core draws them, so they match the PDF and DXF */
export function overlayData(key: string, scale: number, k: number): OverlayData {
  return {
    key,
    symbols: new Map(call<SymbolData[]>('symbols', { scale: scale / k }).map((x) => [x.id, x])),
    runs: call<RunData[]>('runs.drawing', { scale: scale / k }),
  }
}

export function drawOverlay(ctx: CanvasRenderingContext2D, plan: Plan, design: Design, data: OverlayData, l: Layout, o: PlanOptions) {
  const { k, s, pt } = l
  const map = (x: number, y: number) => pt({ x, y })
  const shown = (layer: string) => layer === 'none' || !o.layers || o.layers.has(layer)
  for (const r of data.runs) {
    if (!shown(r.layer) || o.hiddenIds?.has(r.id)) continue
    const strong = !o.focus || layerTrade(r.layer) === o.focus
    ctx.globalAlpha = strong ? 1 : 0.25
    renderShapes(ctx, strong ? r.shapes : r.shapes.filter((x) => x[0] !== 't'), map, { color: r.color, width: (r.id === o.selection?.route ? 3.2 : 1.7) * k, scale: s })
  }
  ctx.globalAlpha = 1
  if (o.draft?.length) {
    const color = o.draftColor ?? '#c62828'
    ctx.save()
    ctx.strokeStyle = color
    ctx.fillStyle = color
    ctx.lineWidth = 2.3 * k
    ctx.setLineDash([6 * k, 4 * k])
    ctx.beginPath()
    o.draft.forEach((p, i) => {
      const q = pt(p)
      if (i) ctx.lineTo(q.x, q.y)
      else ctx.moveTo(q.x, q.y)
    })
    ctx.stroke()
    for (const p of o.draft) {
      const q = pt(p)
      ctx.beginPath()
      ctx.arc(q.x, q.y, 3.5 * k, 0, Math.PI * 2)
      ctx.fill()
    }
    ctx.restore()
  }
  // Floor elements first so that wall and ceiling symbols stay on top
  const rank = (i: Item) => (itemType(i.typeId).mount === 'floor' ? 0 : 1)
  for (const item of [...design.items].sort((a, b) => rank(a) - rank(b))) {
    const symbol = data.symbols.get(item.id)
    if (!symbol || !shown(item.layer) || o.hiddenIds?.has(item.id)) continue
    const t = itemType(item.typeId), strong = !o.focus || t.trade === o.focus, chosen = item.id === o.selection?.item
    const b = shapeBounds(symbol.shapes)
    if (b) {
      const a = pt(v2(b.x0, b.y1)), c = pt(v2(b.x1, b.y0))
      if (chosen) {
        ctx.save()
        ctx.beginPath()
        ctx.roundRect(a.x - 5 * k, a.y - 5 * k, c.x - a.x + 10 * k, c.y - a.y + 10 * k, 5 * k)
        ctx.fillStyle = 'rgba(0,122,255,.12)'
        ctx.fill()
        ctx.strokeStyle = '#007aff'
        ctx.lineWidth = 1.5 * k
        ctx.setLineDash([4 * k, 3 * k])
        ctx.stroke()
        ctx.restore()
      }
      ctx.globalAlpha = strong ? 1 : 0.35
      renderShapes(ctx, symbol.shapes, map, { color: symbol.color, width: (symbol.scaled ? 0.9 : 1.15) * k * (chosen ? 1.6 : 1), scale: s })
      if (item.status === 'existing' && !symbol.scaled) text(ctx, 'E', c.x + 3 * k, a.y, { size: 6.5 * k, weight: 800, color: symbol.color })
      ctx.globalAlpha = 1
    }
    if (strong && t.mount !== 'floor') {
      const p = pt(item.position)
      const wall = item.wallId ? plan.walls.find((w) => w.id === item.wallId) : undefined
      const toward = t.mount === 'wall' && wall ? mul(wall.outward, -1) : v2(0, -1)
      const reach = symbol.scaled ? (item.size ?? t.size ?? { y: 0.2 }).y * s + 8 * k : 24 * k
      text(ctx, item.code, p.x + toward.x * reach, p.y - toward.y * reach, { size: 7.5 * k, weight: 600, color: symbol.color, back: 'rgba(255,255,255,.9)' })
    }
  }
  for (const p of o.points ?? []) {
    const q = pt(p)
    ctx.beginPath()
    ctx.arc(q.x, q.y, 6 * k, 0, Math.PI * 2)
    ctx.fillStyle = 'rgba(0,122,255,.25)'
    ctx.fill()
    ctx.strokeStyle = '#007aff'
    ctx.lineWidth = 1.5 * k
    ctx.stroke()
  }
  if (o.finishes) {
    const color = tradeInfo('finishes').color ?? '#8c4dbf'
    for (const r of plan.rooms) {
      if (r.floorPolygon.length < 3) continue
      const c = pt(centroid(r.floorPolygon)), f = design.finishes.find((x) => x.roomId === r.id)
      catalog.surfaces.forEach((sf, i) => {
        const id = f?.[sf.id as 'walls' | 'ceiling' | 'floor']
        const name = catalog.finishes.find((x) => x.id === id)?.title ?? '—'
        text(ctx, `${sf.title}: ${name}`, c.x, c.y + (i + 1) * 13.5 * k + 14 * k, { size: 9 * k, weight: 500, color: f ? color : '#777', back: 'rgba(255,255,255,.9)' })
      })
    }
  }
}

// MARK: - Hits

export type Hit = { kind: 'column' | 'opening' | 'wall'; id: string } | { kind: 'floor'; id?: string }

export function hitPlan(plan: Plan, p: Vec2, scale: number, hidden?: Set<string>): Hit {
  const tol = Math.max(16 / scale, 0.1)
  const shown = (layer: string) => !hidden?.has(layer)
  const column = shown(planLayer.column) && plan.columns.find((c) => pointInPolygon(p, columnCorners(c, tol / 2)))
  if (column) return { kind: 'column', id: column.id }
  let best = Infinity, opening = '', wall = ''
  for (const o of plan.openings) {
    const w = plan.walls.find((x) => x.id === o.wallId)
    if (!w || !shown(openingLayer(o.kind))) continue
    const d0 = wallDirection(w), base = add(w.start, mul(w.outward, w.thickness / 2))
    const d = segmentDistance(p, add(base, mul(d0, o.centerOffset - o.width / 2)), add(base, mul(d0, o.centerOffset + o.width / 2)))
    if (d < tol + w.thickness / 2 && d < best) {
      best = d
      opening = o.id
    }
  }
  if (opening) return { kind: 'opening', id: opening }
  if (shown(planLayer.wall)) for (const w of plan.walls) {
    const off = mul(w.outward, w.thickness / 2)
    const d = segmentDistance(p, add(w.start, off), add(w.end, off))
    if (d < tol + w.thickness / 2 && d < best) {
      best = d
      wall = w.id
    }
  }
  if (wall) return { kind: 'wall', id: wall }
  return { kind: 'floor', id: plan.rooms.find((r) => pointInPolygon(p, r.floorPolygon))?.id }
}

/** How far a point is from a wall's left corner, seen from its room */
export function alongFromLeft(w: Wall, p: Vec2, rightSign: number) {
  const x = dot(sub(p, w.start), wallDirection(w))
  return rightSign > 0 ? x : w.length - x
}

// MARK: - The view

export interface PlanEvents {
  onTap?: (p: Vec2, tolerance: number, scale: number) => void
  /** True to take the drag (otherwise it moves the view) */
  onDragStart?: (p: Vec2, tolerance: number) => boolean
  onDrag?: (p: Vec2, from: Vec2) => void
  onDragEnd?: () => void
}

export function PlanView({ session, rev, options, events, resetKey }: { session: Session; rev: number; options: PlanOptions; events: PlanEvents; resetKey?: string }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const latest = useRef({ session, rev, options, events })
  latest.current = { session, rev, options, events }
  const view = useRef({ z: 1, x: 0, y: 0, w: 0, h: 0 })
  const cache = useRef<OverlayData | null>(null)
  const stairs = useRef<{ key: string; list: StairShapes[] }>({ key: '', list: [] })
  const frame = useRef(0)

  const layout = (): Layout => {
    const v = view.current
    const phone = v.w < 700
    const base = fitLayout(latest.current.session.plan, v.w, v.h, 1, phone || v.h < 420 ? 36 : 56, 40)
    // Texts shrink with a small plan so that they stay apart, and grow a little when zoomed in
    const k = Math.min(phone ? 1 : 1.15, Math.max(0.62, base.s / 52)) * Math.min(1.5, Math.max(0.9, Math.pow(v.z, 0.35)))
    const o = base.pt(v2(0, 0)), cx = v.w / 2, cy = v.h / 2
    return makeLayout(base.s * v.z, cx + (o.x - cx) * v.z + v.x, cy + (o.y - cy) * v.z + v.y, k)
  }

  const draw = () => {
    frame.current = 0
    const el = canvas.current
    if (!el || !view.current.w) return
    const { session: s, options: o, rev: r } = latest.current
    const ratio = Math.min(devicePixelRatio || 1, 2.5), { w, h } = view.current
    if (el.width !== Math.round(w * ratio) || el.height !== Math.round(h * ratio)) {
      el.width = Math.round(w * ratio)
      el.height = Math.round(h * ratio)
    }
    const ctx = el.getContext('2d')!
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
    ctx.direction = isArabic ? 'rtl' : 'ltr'
    ctx.fillStyle = '#fff'
    ctx.fillRect(0, 0, w, h)
    const l = layout()
    const stairKey = `${s.project.id}|${r}`
    if (stairs.current.key !== stairKey) stairs.current = { key: stairKey, list: s.plan.stairs?.length ? call<StairShapes[]>('stairs.shapes') : [] }
    drawPlan(ctx, s.plan, l, w, h, o, stairs.current.list)
    if (o.trades || o.draft || o.points) {
      const key = `${s.project.id}|${r}|${Math.round(Math.log2(l.s) * 5)}`
      if (cache.current?.key !== key) {
        try {
          cache.current = overlayData(key, l.s, l.k)
        } catch (e) {
          console.warn(e)
        }
      }
      if (cache.current) drawOverlay(ctx, s.plan, s.design, o.trades ? cache.current : { key, symbols: new Map(), runs: [] }, l, o)
    }
    drawTitle(ctx, s.plan, s.project.name, 0.72, 16, w)
  }
  const redraw = () => {
    if (!frame.current) frame.current = requestAnimationFrame(draw)
  }

  useEffect(() => { redraw() })
  useEffect(() => {
    Object.assign(view.current, { z: 1, x: 0, y: 0 })
    redraw()
  }, [resetKey])

  useEffect(() => {
    const el = canvas.current!
    const size = new ResizeObserver(() => {
      view.current.w = el.clientWidth
      view.current.h = el.clientHeight
      redraw()
    })
    size.observe(el)
    const pointers = new Map<number, Vec2>()
    let start: Vec2 | null = null, startTime = 0, moved = false, from: Vec2 = v2(0, 0)
    let mode: 'pan' | 'drag' | 'pinch' | null = null
    let pinch = { d: 1, x: 0, y: 0 }
    const at = (e: PointerEvent | WheelEvent): Vec2 => {
      const r = el.getBoundingClientRect()
      return v2(e.clientX - r.left, e.clientY - r.top)
    }
    const tolerance = (s: number) => Math.max(0.04, 22 / s)
    const zoomAt = (p: Vec2, factor: number) => {
      const v = view.current
      const z = Math.min(12, Math.max(0.6, v.z * factor)), f = z / v.z
      const cx = v.w / 2, cy = v.h / 2
      v.x = p.x - cx - (p.x - cx - v.x) * f
      v.y = p.y - cy - (p.y - cy - v.y) * f
      v.z = z
      redraw()
    }
    const pinchState = () => {
      const [a, b] = [...pointers.values()]
      return { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }
    }
    const down = (e: PointerEvent) => {
      try { el.setPointerCapture(e.pointerId) } catch { /* a pointer that ended already */ }
      pointers.set(e.pointerId, at(e))
      if (pointers.size === 2) {
        if (mode === 'drag') latest.current.events.onDragEnd?.()
        mode = 'pinch'
        moved = true
        pinch = pinchState()
        return
      }
      start = at(e)
      startTime = performance.now()
      moved = false
      const l = layout()
      from = l.plan(start.x, start.y)
      mode = e.button === 0 && latest.current.events.onDragStart?.(from, tolerance(l.s)) ? 'drag' : 'pan'
    }
    const move = (e: PointerEvent) => {
      if (!pointers.has(e.pointerId)) return
      const p = at(e), last = pointers.get(e.pointerId)!
      pointers.set(e.pointerId, p)
      if (mode === 'pinch' && pointers.size >= 2) {
        const n = pinchState()
        view.current.x += n.x - pinch.x
        view.current.y += n.y - pinch.y
        zoomAt(v2(n.x, n.y), n.d / pinch.d)
        pinch = n
        return
      }
      if (start && !moved && Math.hypot(p.x - start.x, p.y - start.y) > (e.pointerType === 'mouse' ? 4 : 9)) moved = true
      if (!moved) return
      if (mode === 'pan') {
        view.current.x += p.x - last.x
        view.current.y += p.y - last.y
        redraw()
      } else if (mode === 'drag') {
        latest.current.events.onDrag?.(layout().plan(p.x, p.y), from)
      }
    }
    const up = (e: PointerEvent) => {
      if (!pointers.delete(e.pointerId) || pointers.size) return
      if (mode === 'drag' && moved) latest.current.events.onDragEnd?.()
      if (e.type === 'pointerup' && !moved && start && performance.now() - startTime < 700) {
        const l = layout()
        latest.current.events.onTap?.(l.plan(start.x, start.y), tolerance(l.s), l.s)
      }
      mode = null
      start = null
    }
    const wheel = (e: WheelEvent) => {
      e.preventDefault()
      zoomAt(at(e), Math.exp(-e.deltaY * (e.ctrlKey ? 0.012 : 0.0016)))
    }
    const zoomEvent = (e: Event) => {
      const f = (e as CustomEvent<number>).detail
      if (f === 0) {
        Object.assign(view.current, { z: 1, x: 0, y: 0 })
        redraw()
      } else zoomAt(v2(view.current.w / 2, view.current.h / 2), f)
    }
    el.addEventListener('pointerdown', down)
    el.addEventListener('pointermove', move)
    el.addEventListener('pointerup', up)
    el.addEventListener('pointercancel', up)
    el.addEventListener('wheel', wheel, { passive: false })
    el.addEventListener('plan-zoom', zoomEvent)
    return () => {
      size.disconnect()
      cancelAnimationFrame(frame.current)
      frame.current = 0
    }
  }, [])

  return <canvas ref={canvas} class="plan" />
}

export const zoomPlan = (factor: number) =>
  document.querySelector('canvas.plan')?.dispatchEvent(new CustomEvent('plan-zoom', { detail: factor }))
