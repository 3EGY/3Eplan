// Plan shapes from the core drawn on a canvas or as a small picture
import { symbols } from './core'
import type { Shape, Vec2 } from './model'

export type Map2 = (x: number, y: number) => { x: number; y: number }
export const uiFont = '"Segoe UI", -apple-system, "Noto Sans Arabic", Tahoma, sans-serif'

export interface RenderStyle { color: string; width: number; fill?: number; scale: number; font?: string; minText?: number }

/** `map` turns plan metres into canvas points; `scale` is points per metre */
export function renderShapes(ctx: CanvasRenderingContext2D, shapes: Shape[], map: Map2, style: RenderStyle) {
  const { color, width, scale } = style
  const fill = style.fill ?? 0.9
  ctx.save()
  ctx.strokeStyle = color
  ctx.fillStyle = color
  ctx.lineWidth = width
  ctx.lineJoin = 'round'
  ctx.lineCap = 'round'
  const alpha = ctx.globalAlpha
  const inner = (on: number) => {
    if (!on || fill <= 0) return
    ctx.globalAlpha = alpha * fill
    ctx.fill()
    ctx.globalAlpha = alpha
  }
  for (const s of shapes) {
    const n = s as number[]
    ctx.beginPath()
    switch (s[0]) {
      case 'l': {
        const a = map(n[1], n[2]), b = map(n[3], n[4])
        ctx.moveTo(a.x, a.y)
        ctx.lineTo(b.x, b.y)
        ctx.stroke()
        break
      }
      case 'p': {
        for (let i = 3; i + 1 < n.length; i += 2) {
          const q = map(n[i], n[i + 1])
          if (i === 3) ctx.moveTo(q.x, q.y)
          else ctx.lineTo(q.x, q.y)
        }
        if (n[1]) ctx.closePath()
        inner(n[2])
        ctx.stroke()
        break
      }
      case 'c': {
        const c = map(n[1], n[2])
        ctx.arc(c.x, c.y, Math.max(0, n[3] * scale), 0, Math.PI * 2)
        inner(n[4])
        ctx.stroke()
        break
      }
      case 'a': {
        let sweep = n[5] - n[4]
        while (sweep <= 0) sweep += 360
        const steps = Math.max(8, Math.ceil(sweep / 8))
        for (let i = 0; i <= steps; i++) {
          const t = ((n[4] + (sweep * i) / steps) * Math.PI) / 180
          const q = map(n[1] + Math.cos(t) * n[3], n[2] + Math.sin(t) * n[3])
          if (i === 0) ctx.moveTo(q.x, q.y)
          else ctx.lineTo(q.x, q.y)
        }
        ctx.stroke()
        break
      }
      case 't': {
        const size = Math.max(style.minText ?? 4, n[4] * scale)
        const p = map(n[2], n[3])
        ctx.save()
        ctx.translate(p.x, p.y)
        ctx.rotate((-n[5] * Math.PI) / 180)
        ctx.font = `${style.font ?? 'bold'} ${size}px ${uiFont}`
        ctx.textBaseline = 'middle'
        ctx.textAlign = n[6] < 0 ? 'left' : n[6] > 0 ? 'right' : 'center'
        ctx.fillText(String(s[1]), 0, 0)
        ctx.restore()
        break
      }
    }
  }
  ctx.restore()
}

export function shapePoints(shapes: Shape[]): Vec2[] {
  const out: Vec2[] = []
  for (const s of shapes) {
    const n = s as number[]
    if (s[0] === 'l') out.push({ x: n[1], y: n[2] }, { x: n[3], y: n[4] })
    else if (s[0] === 'p') for (let i = 3; i + 1 < n.length; i += 2) out.push({ x: n[i], y: n[i + 1] })
    else if (s[0] === 'c' || s[0] === 'a') out.push({ x: n[1] - n[3], y: n[2] - n[3] }, { x: n[1] + n[3], y: n[2] + n[3] })
    else out.push({ x: n[2], y: n[3] })
  }
  return out
}

export function shapeBounds(shapes: Shape[]) {
  const pts = shapePoints(shapes)
  if (!pts.length) return null
  return {
    x0: Math.min(...pts.map((p) => p.x)), y0: Math.min(...pts.map((p) => p.y)),
    x1: Math.max(...pts.map((p) => p.x)), y1: Math.max(...pts.map((p) => p.y)),
  }
}

/** The CAD symbol of an element type */
export function SymbolIcon({ type, size = 30, color = 'currentColor' }: { type: string; size?: number; color?: string }) {
  const shapes = symbols[type] ?? []
  const b = shapeBounds(shapes) ?? { x0: 0, y0: 0, x1: 1, y1: 1 }
  const span = Math.max(b.x1 - b.x0, b.y1 - b.y0, 0.05)
  const k = 88 / span, mx = (b.x0 + b.x1) / 2, my = (b.y0 + b.y1) / 2
  const X = (x: number) => +(50 + (x - mx) * k).toFixed(2), Y = (y: number) => +(50 - (y - my) * k).toFixed(2)
  return (
    <svg class="symbol" width={size} height={size} viewBox="0 0 100 100" fill="none" stroke={color} stroke-width={110 / size} stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      {shapes.map((s) => {
        const n = s as number[]
        switch (s[0]) {
          case 'l': return <line x1={X(n[1])} y1={Y(n[2])} x2={X(n[3])} y2={Y(n[4])} />
          case 'p': {
            const pts: string[] = []
            for (let i = 3; i + 1 < n.length; i += 2) pts.push(`${X(n[i])},${Y(n[i + 1])}`)
            const fill = n[2] ? color : 'none'
            return n[1] ? <polygon points={pts.join(' ')} fill={fill} /> : <polyline points={pts.join(' ')} fill={fill} />
          }
          case 'c': return <circle cx={X(n[1])} cy={Y(n[2])} r={+(n[3] * k).toFixed(2)} fill={n[4] ? color : 'none'} />
          case 'a': {
            let sweep = n[5] - n[4]
            while (sweep <= 0) sweep += 360
            const at = (d: number) => [X(n[1] + Math.cos((d * Math.PI) / 180) * n[3]), Y(n[2] + Math.sin((d * Math.PI) / 180) * n[3])]
            const [ax, ay] = at(n[4]), [bx, by] = at(n[4] + Math.min(sweep, 359.9))
            const r = +(n[3] * k).toFixed(2)
            return <path d={`M${ax} ${ay}A${r} ${r} 0 ${sweep > 180 ? 1 : 0} 0 ${bx} ${by}`} />
          }
          default:
            return <text x={X(n[2])} y={Y(n[3])} font-size={Math.max(10, n[4] * k)} fill={color} stroke="none" text-anchor="middle" dominant-baseline="central" font-weight="700">{String(s[1])}</text>
        }
      })}
    </svg>
  )
}
