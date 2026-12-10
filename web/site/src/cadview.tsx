// The canvas a drawing is shown and worked on: pan and zoom, taps, drags for tools, the pointer
import { useEffect, useRef } from 'preact/hooks'
import type { Opened, Paths, View } from './cad'
import { drawDrawing, fitView, toDrawing } from './cad'
import type { Vec2 } from './model'
import { v2 } from './model'

export type Phase = 'began' | 'changed' | 'ended' | 'cancelled'
export interface DrawingEvents {
  onTap?: (p: Vec2, unitsPerPoint: number) => void
  /** With it, dragging works a tool and two fingers (or the right or middle button) move the view */
  onDrag?: (phase: Phase, p: Vec2, unitsPerPoint: number) => void
  onHover?: (p: Vec2 | null, unitsPerPoint: number) => void
  onSecondary?: (p: Vec2, unitsPerPoint: number) => void
}

/** Holds where the view is; `redraw` and `fit` work once the canvas is on the page */
export class ViewPort {
  view: View = { s: 0, x: 0, y: 0 }
  redraw: () => void = () => {}
  fit: () => void = () => { this.view.s = 0 }
  zoom: (factor: number) => void = () => {}
}

export function DrawingCanvas({ open, paths, port, rev, underlay, opacity = 0.35, over, cursor, ...events }: {
  open: Opened; paths: Paths; port: ViewPort; rev?: unknown; underlay?: CanvasImageSource | null; opacity?: number; cursor?: string
  /** Drawn on top, in screen points */
  over?: (ctx: CanvasRenderingContext2D, dpr: number, w: number, h: number, view: View) => void
} & DrawingEvents) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const latest = useRef({ open, paths, underlay, opacity, over, events })
  latest.current = { open, paths, underlay, opacity, over, events }

  useEffect(() => {
    const el = canvas.current!, ctx = el.getContext('2d')!
    let frame = 0, w = 1, h = 1
    const paint = () => {
      frame = 0
      const l = latest.current, dpr = Math.min(devicePixelRatio || 1, 2)
      w = Math.max(1, el.clientWidth)
      h = Math.max(1, el.clientHeight)
      const pw = Math.round(w * dpr), ph = Math.round(h * dpr)
      if (el.width !== pw || el.height !== ph) {
        el.width = pw
        el.height = ph
      }
      if (port.view.s <= 0) port.view = fitView(l.open.bounds, w, h)
      ctx.setTransform(1, 0, 0, 1, 0, 0)
      ctx.clearRect(0, 0, pw, ph)
      drawDrawing(ctx, dpr, w, h, port.view, l.open, l.paths, { underlay: l.underlay, opacity: l.opacity })
      if (l.over) {
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0)
        l.over(ctx, dpr, w, h, port.view)
      }
    }
    const redraw = () => { if (!frame) frame = requestAnimationFrame(paint) }
    const zoomAt = (p: Vec2, factor: number) => {
      const v = port.view, fit = fitView(latest.current.open.bounds, w, h).s
      const s = Math.min(fit * 4000, Math.max(fit * 0.1, v.s * factor))
      const at = toDrawing(v, w, h, p)
      port.view = { s, x: at.x - (p.x - w / 2) / s, y: at.y + (p.y - h / 2) / s }
      redraw()
    }
    port.redraw = redraw
    port.fit = () => {
      port.view.s = 0
      redraw()
    }
    port.zoom = (f) => zoomAt(v2(w / 2, h / 2), f)
    const size = new ResizeObserver(redraw)
    size.observe(el)

    const pointers = new Map<number, Vec2>()
    let start: Vec2 | null = null, startTime = 0, moved = false, button = 0
    let mode: 'pan' | 'drag' | 'pinch' | null = null
    let pinch = { d: 1, x: 0, y: 0 }
    const at = (e: PointerEvent | WheelEvent | MouseEvent): Vec2 => {
      const r = el.getBoundingClientRect()
      return v2(e.clientX - r.left, e.clientY - r.top)
    }
    const point = (p: Vec2) => toDrawing(port.view, w, h, p)
    const upp = () => 1 / port.view.s
    const pinchState = () => {
      const [a, b] = [...pointers.values()]
      return { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }
    }
    const pan = (dx: number, dy: number) => {
      const v = port.view
      port.view = { s: v.s, x: v.x - dx / v.s, y: v.y + dy / v.s }
      redraw()
    }
    const down = (e: PointerEvent) => {
      try { el.setPointerCapture(e.pointerId) } catch { /* a pointer that ended already */ }
      pointers.set(e.pointerId, at(e))
      if (pointers.size === 2) {
        if (mode === 'drag' && moved) latest.current.events.onDrag?.('cancelled', point(at(e)), upp())
        mode = 'pinch'
        moved = true
        pinch = pinchState()
        return
      }
      start = at(e)
      startTime = performance.now()
      moved = false
      button = e.button
      mode = e.button === 0 && latest.current.events.onDrag ? 'drag' : 'pan'
    }
    const move = (e: PointerEvent) => {
      const p = at(e)
      if (!pointers.has(e.pointerId)) {
        if (e.pointerType !== 'touch') latest.current.events.onHover?.(point(p), upp())
        return
      }
      const last = pointers.get(e.pointerId)!
      pointers.set(e.pointerId, p)
      if (mode === 'pinch' && pointers.size >= 2) {
        const n = pinchState()
        pan(n.x - pinch.x, n.y - pinch.y)
        zoomAt(v2(n.x, n.y), n.d / pinch.d)
        pinch = n
        return
      }
      if (start && !moved && Math.hypot(p.x - start.x, p.y - start.y) > (e.pointerType === 'mouse' ? 4 : 9)) {
        moved = true
        if (mode === 'drag') latest.current.events.onDrag?.('began', point(start), upp())
      }
      if (!moved) return
      if (mode === 'pan') pan(p.x - last.x, p.y - last.y)
      else if (mode === 'drag') latest.current.events.onDrag?.('changed', point(p), upp())
    }
    const up = (e: PointerEvent) => {
      if (!pointers.delete(e.pointerId) || pointers.size) return
      const p = at(e)
      if (mode === 'drag' && moved) latest.current.events.onDrag?.(e.type === 'pointerup' ? 'ended' : 'cancelled', point(p), upp())
      if (e.type === 'pointerup' && !moved && start && performance.now() - startTime < 800) {
        if (button === 0) latest.current.events.onTap?.(point(start), upp())
        else if (button === 2) latest.current.events.onSecondary?.(point(start), upp())
      }
      mode = null
      start = null
    }
    const leave = () => latest.current.events.onHover?.(null, upp())
    const wheel = (e: WheelEvent) => {
      e.preventDefault()
      zoomAt(at(e), Math.exp(-e.deltaY * (e.ctrlKey ? 0.012 : 0.0016)))
    }
    const menu = (e: Event) => e.preventDefault()
    el.addEventListener('pointerdown', down)
    el.addEventListener('pointermove', move)
    el.addEventListener('pointerup', up)
    el.addEventListener('pointercancel', up)
    el.addEventListener('pointerleave', leave)
    el.addEventListener('wheel', wheel, { passive: false })
    el.addEventListener('contextmenu', menu)
    redraw()
    return () => {
      size.disconnect()
      cancelAnimationFrame(frame)
      port.redraw = () => {}
      port.fit = () => { port.view.s = 0 }
    }
  }, [])

  useEffect(() => port.redraw(), [open, paths, rev, underlay, opacity, over])
  return <canvas ref={canvas} style={{ cursor: cursor ?? 'grab' }} dir="ltr" />
}
