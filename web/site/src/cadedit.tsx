// Full editing of a drawing (as DrawingEditorScreen in the app): select, move, rotate, copy, erase, and draw lines,
// rectangles, circles and texts with snapping, ortho and typed lengths
import { signal } from '@preact/signals'
import { useEffect, useMemo, useState } from 'preact/hooks'
import type { DrawingDoc, Entity, Opened, View } from './cad'
import { chosenPath, enter, ortho, snap, snapPoints, toScreen } from './cad'
import type { Phase, ViewPort } from './cadview'
import { DrawingCanvas } from './cadview'
import { isArabic, parseNumber, tr } from './i18n'
import type { Vec2 } from './model'
import { add, len, mul, sub, v2 } from './model'
import { hideOnlyLayer, LayerRows, moveLayer, openLayers, setLayerVisible, showOnlyLayer } from './drawings'
import { renderShapes } from './shapes'
import { askText, attempt, cls, Icon, IconButton, message, NavBar, openMenu, openSheet, Segmented, Select, Sheet, TextRow, toast, usePref, useWide } from './ui'

type Tool = 'select' | 'line' | 'rectangle' | 'circle' | 'text' | 'erase'
const tools: [Tool, string, string][] = [
  ['select', 'pointer', tr('Select', 'تحديد')], ['line', 'minus', tr('Line', 'خط')], ['rectangle', 'rect', tr('Rectangle', 'مستطيل')],
  ['circle', 'circle', tr('Circle', 'دائرة')], ['text', 'text', tr('Text', 'نص')], ['erase', 'eraser', tr('Eraser', 'ممحاة')],
]
const hints: Record<Tool, string> = {
  select: tr('Tap to select. Drag a line to move it. Drag on empty space: to the right picks what is inside, to the left what it touches. The wheel zooms; the right button moves the view.', 'اضغط للتحديد. اسحب خطًا لنقله. اسحب في مكان فارغ: لليمين يحدد ما بداخل المستطيل، ولليسار ما يلمسه. عجلة الماوس للتكبير، والزر الأيمن لتحريك المخطط.'),
  line: tr('Tap or drag to draw lines one after another. Ends and middles snap. “Finish” ends the chain.', 'اضغط أو اسحب لرسم خطوط متتالية. الأطراف والمنتصفات تلتقط. «إنهاء» يوقف السلسلة.'),
  rectangle: tr('Tap two opposite corners, or drag from one to the other.', 'اضغط ركنين متقابلين، أو اسحب من ركن للآخر.'),
  circle: tr('Tap the centre, then a point on the circle.', 'اضغط المركز، ثم نقطة على الدائرة.'),
  text: tr('Tap where the text goes.', 'اضغط حيث تريد كتابة النص.'),
  erase: tr('Drag over lines: only the parts you pass over are erased.', 'اسحب فوق الخطوط: يُمسح فقط ما تمر عليه.'),
}

/** Copied entities stay while going from one drawing to another */
let clipboard: Entity[] = []

const moved = (e: Entity, d: Vec2): Entity => ({
  ...e, points: e.points.map((v, i) => v + (i % 2 ? d.y : d.x)), ...(e.arc ? { arc: [e.arc[0] + d.x, e.arc[1] + d.y, ...e.arc.slice(2)] } : {}),
})
const same = (a: Opened, b: Opened) => a.drawing.entities.length === b.drawing.entities.length
  && a.drawing.entities.every((e, i) => {
    const o = b.drawing.entities[i]
    return e.points.length === o.points.length && e.points.every((v, k) => v === o.points[k]) && (e.arc?.every((v, k) => v === o.arc?.[k]) ?? true)
  })

class Editor {
  rev = signal(0)
  tool: Tool = 'select'
  selection = new Set<number>()
  draft: Vec2[] = []
  hover: Vec2 | null = null
  snapped: Vec2 | null = null
  box: { start: Vec2; end: Vec2 } | null = null
  moveDelta: Vec2 | null = null
  stroke: Vec2[] = []
  layer: string
  snapOn = localStorage.getItem('drawingEditor.snap') !== 'false'
  orthoOn = localStorage.getItem('drawingEditor.ortho') === 'true'
  brush = Number(localStorage.getItem('drawingEditor.brush')) || 18
  eraseWhole = localStorage.getItem('drawingEditor.eraseWhole') === 'true'
  private drag: 'move' | 'box' | 'erase' | 'draw' | null = null
  private moveBase = v2(0, 0)
  private moveTargets: Vec2[] = []
  private eraseStart: Opened | null = null
  private eraseWaiting: Vec2[] = []
  private eraseBusyUntil = 0
  private highlight: { key: Opened; size: string; path: Path2D } | null = null

  constructor(public doc: DrawingDoc, public port: ViewPort) {
    this.layer = doc.d.layers.find((l) => l.visible)?.id ?? doc.d.layers[0]?.id ?? '0'
  }

  bump = () => { this.rev.value++ }
  keep(key: 'snap' | 'ortho' | 'brush' | 'eraseWhole', value: boolean | number) { localStorage.setItem(`drawingEditor.${key}`, String(value)) }

  setTool(t: Tool) {
    this.tool = t
    this.reset()
  }

  reset() {
    this.draft = []
    this.hover = this.snapped = this.box = this.moveDelta = null
    this.stroke = []
    this.drag = null
    this.bump()
  }

  /** A change by the core, with what is chosen after it */
  edit(op: string, args: Parameters<DrawingDoc['edit']>[1] = {}) {
    const out = attempt(() => this.doc.edit(op, args))
    if (out) this.selection = new Set(out)
    this.trim()
    return out
  }

  private trim() {
    const n = this.doc.d.entities.length
    this.selection = new Set([...this.selection].filter((i) => i < n))
    this.bump()
  }

  undo() {
    this.reset()
    this.selection.clear()
    this.doc.undo()
    this.bump()
  }
  redo() {
    this.reset()
    this.selection.clear()
    this.doc.redo()
    this.bump()
  }

  /** The point to use for a click: a nearby end or middle, or level with the last point */
  private place(p: Vec2, upp: number): Vec2 {
    if (this.snapOn) {
      const s = snap(p, [...this.draft, ...this.doc.snaps(true)], 16 * upp)
      if (s) return (this.snapped = s)
    }
    this.snapped = null
    const last = this.draft.at(-1)
    return this.orthoOn && last ? ortho(p, last) : p
  }

  // MARK: The pointer

  pointer(p: Vec2 | null, upp: number) {
    if (this.drag) return
    if (!p) this.hover = this.snapped = null
    else if (this.tool === 'line' || this.tool === 'rectangle' || this.tool === 'circle') {
      const q = this.place(p, upp)
      this.hover = this.draft.length ? q : null
    } else if (this.tool === 'text') this.place(p, upp)
    else return
    this.port.redraw()
  }

  tap(p: Vec2, upp: number) {
    switch (this.tool) {
      case 'select': {
        const i = this.doc.pick(p, 12 * upp)
        if (i === null) this.selection.clear()
        else if (!this.selection.delete(i)) this.selection.add(i)
        break
      }
      case 'line':
      case 'rectangle':
      case 'circle':
        this.addPoint(this.place(p, upp))
        this.snapped = null
        break
      case 'text':
        void this.addText(this.place(p, upp), 14 * upp)
        this.snapped = null
        break
      case 'erase': {
        const before = this.doc.open
        this.doc.edit('erase', { points: [p], value: this.brush * upp, crossing: this.eraseWhole }, false)
        if (!same(before, this.doc.open)) this.doc.remember(before.drawing)
        this.selection.clear()
      }
    }
    this.bump()
  }

  secondary(p: Vec2, upp: number) {
    const i = this.tool === 'select' ? this.doc.pick(p, 12 * upp) : null
    if (i === null) this.finish()
    else if (!this.selection.has(i)) this.selection = new Set([i])
    this.bump()
  }

  private async addText(at: Vec2, height: number) {
    const text = await askText(tr('Text', 'نص'), '', tr('Text', 'النص'), tr('Add', 'إضافة'))
    if (text) this.edit('add', { entity: { kind: 'text', layer: this.layer, points: [at.x, at.y], text, size: [height, 0] } })
    this.selection.clear()
    this.bump()
  }

  private addEntity(entity: Entity) {
    if (!this.doc.d.layers.some((l) => l.id === this.layer)) this.doc.edit('addLayer', { layer: this.layer })
    attempt(() => this.doc.edit('add', { entity }))
  }

  addPoint(q: Vec2) {
    const last = this.draft.at(-1)
    if (this.tool === 'line') {
      if (last) {
        if (len(sub(q, last)) < 1e-9) return
        this.addEntity({ kind: 'line', layer: this.layer, points: [last.x, last.y, q.x, q.y] })
      }
      this.draft.push(q)
    } else if (!last) this.draft = [q]
    else if (this.tool === 'rectangle') {
      if (Math.abs(q.x - last.x) < 1e-9 || Math.abs(q.y - last.y) < 1e-9) return
      this.addEntity({ kind: 'polyline', layer: this.layer, points: [last.x, last.y, q.x, last.y, q.x, q.y, last.x, q.y], closed: true })
      this.draft = []
    } else if (this.tool === 'circle') {
      const r = len(sub(q, last))
      if (r < 1e-9) return
      this.addEntity({ kind: 'circle', layer: this.layer, points: [], arc: [last.x, last.y, r, 0, 360] })
      this.draft = []
    }
    this.hover = null
    this.bump()
  }

  closeLine() {
    if (this.draft.length < 3) return
    this.addPoint(this.draft[0])
    this.reset()
  }

  addTyped(length: number, degrees: number) {
    const last = this.draft.at(-1)
    if (!last) return
    const t = (degrees * Math.PI) / 180
    this.addPoint(this.tool === 'circle' ? add(last, v2(length, 0)) : v2(last.x + length * Math.cos(t), last.y + length * Math.sin(t)))
  }

  /** Return or a right click: ends the line, or lets the selection go */
  finish() {
    if (this.draft.length) this.reset()
    else this.selection.clear()
    this.bump()
  }

  // MARK: Dragging

  drags(phase: Phase, p: Vec2, upp: number) {
    if (phase === 'began') this.begin(p, upp)
    else if (phase === 'changed') this.change(p, upp)
    else if (phase === 'ended') this.end(upp)
    else this.cancel()
    this.port.redraw()
  }

  private begin(p: Vec2, upp: number) {
    if (this.tool === 'select') {
      const i = this.doc.pick(p, 12 * upp)
      if (i === null) {
        this.drag = 'box'
        this.box = { start: p, end: p }
        return
      }
      if (!this.selection.has(i)) this.selection = new Set([i])
      this.drag = 'move'
      const d = this.doc.d
      const own = this.snapOn ? snapPoints({ ...d, entities: this.chosen() }, true) : []
      this.moveBase = snap(p, own, 16 * upp) ?? p
      this.moveTargets = this.snapOn ? snapPoints(d, true, this.selection) : []
      this.moveDelta = v2(0, 0)
      this.bump()
    } else if (this.tool === 'erase') {
      this.drag = 'erase'
      this.eraseStart = this.doc.open
      this.stroke = [p]
      this.eraseWaiting = [p]
      this.eraseNow(upp)
    } else if (this.tool !== 'text') {
      this.drag = 'draw'
      if (!this.draft.length) this.draft = [this.place(p, upp)]
      this.hover = this.place(p, upp)
    }
  }

  private change(p: Vec2, upp: number) {
    if (this.drag === 'move') {
      const s = this.snapOn ? snap(p, this.moveTargets, 16 * upp) : null
      this.snapped = s
      let target = s ?? p
      if (this.orthoOn && !s) target = ortho(target, this.moveBase)
      this.moveDelta = sub(target, this.moveBase)
    } else if (this.drag === 'box' && this.box) this.box.end = p
    else if (this.drag === 'draw') this.hover = this.place(p, upp)
    else if (this.drag === 'erase') {
      this.stroke.push(p)
      this.eraseWaiting.push(p)
      if (performance.now() >= this.eraseBusyUntil) this.eraseNow(upp)
    }
  }

  /** Erases under the stroke as it goes; big drawings are given time between steps */
  private eraseNow(upp: number) {
    const points = this.eraseWaiting
    if (!points.length) return
    this.eraseWaiting = [points[points.length - 1]]
    const t = performance.now()
    attempt(() => this.doc.edit('erase', { points, value: this.brush * upp, crossing: this.eraseWhole }, false))
    const took = performance.now() - t
    this.eraseBusyUntil = performance.now() + took * 1.5
  }

  private end(upp: number) {
    const kind = this.drag
    this.drag = null
    if (kind === 'move') {
      const d = this.moveDelta
      this.moveDelta = this.snapped = null
      if (d && len(d) > 0) this.edit('move', { chosen: [...this.selection], x: d.x, y: d.y })
    } else if (kind === 'box' && this.box) {
      const { start, end } = this.box
      for (const i of this.doc.select(start, end, end.x < start.x)) this.selection.add(i)
      this.box = null
    } else if (kind === 'draw') {
      const end = this.hover
      if (end && !(this.draft.length === 1 && len(sub(end, this.draft[0])) < 1e-9)) this.addPoint(end)
      this.hover = this.snapped = null
    } else if (kind === 'erase') {
      if (this.eraseWaiting.length > 1) this.eraseNow(upp)
      this.stroke = []
      if (this.eraseStart && !same(this.eraseStart, this.doc.open)) {
        this.doc.remember(this.eraseStart.drawing)
        this.selection.clear()
      }
      this.eraseStart = null
    }
    this.bump()
  }

  private cancel() {
    if (this.drag === 'erase' && this.eraseStart) this.doc.set(this.eraseStart.drawing)
    if (this.drag === 'draw' && this.draft.length === 1) this.draft = []
    this.eraseStart = this.hover = this.snapped = this.box = this.moveDelta = null
    this.stroke = []
    this.drag = null
    this.bump()
  }

  // MARK: The selection

  chosen(): Entity[] { return [...this.selection].sort((a, b) => a - b).map((i) => this.doc.d.entities[i]).filter(Boolean) }

  selectAll() {
    const shown = new Set(this.doc.d.layers.filter((l) => l.visible).map((l) => l.id))
    this.selection = new Set(this.doc.d.entities.map((e, i) => (shown.has(e.layer) ? i : -1)).filter((i) => i >= 0))
    this.bump()
  }

  copy() {
    if (!this.selection.size) return
    clipboard = this.chosen()
    toast(tr(`${clipboard.length} copied`, `تم نسخ ${clipboard.length}`))
    this.bump()
  }

  cut() {
    this.copy()
    this.remove()
  }

  remove() {
    if (!this.selection.size) return
    this.edit('delete', { chosen: [...this.selection] })
  }

  paste() {
    if (!clipboard.length) return
    const { x, y } = this.port.view
    this.setTool('select')
    this.edit('paste', { entities: clipboard, x, y })
  }

  duplicate() {
    if (!this.selection.size) return
    const step = 24 / Math.max(this.port.view.s, 1e-9)
    this.edit('paste', { entities: this.chosen().map((e) => moved(e, v2(step, -step))) })
  }

  rotate(value: number) { if (this.selection.size) this.edit('rotate', { chosen: [...this.selection], value }) }
  toLayer(layer: string) { this.edit('layer', { chosen: [...this.selection], layer }) }

  /** The chosen lines are the steps of stairs */
  makeStairs() {
    const before = this.doc.d.stairs?.length ?? 0
    if (!this.edit('makeStairs', { chosen: [...this.selection] })) return
    const now = this.doc.d.stairs ?? []
    toast(now.length > before ? tr(`Stairs ${now.at(-1)!.id} made. Their way up and sizes are in “3D”.`, `تم إنشاء الدرج ${now.at(-1)!.id}. اتجاه صعوده ومقاساته في «3D».`) : tr('These stairs are there already', 'هذا الدرج موجود بالفعل'))
  }

  async changeText() {
    const text = await askText(tr('Text', 'نص'), this.chosen()[0]?.text ?? '', tr('Text', 'النص'))
    if (text) this.edit('text', { chosen: [...this.selection], text })
  }

  /** Exactly two lines are chosen: they can be joined at a corner */
  get corner() { return this.selection.size === 2 && this.chosen().every((e) => e.kind === 'line') }

  async cleanUp() {
    const b = this.doc.open.bounds
    if (!b) return
    const chosen = [...this.selection], before = this.doc.open
    const lines = (chosen.length ? this.chosen() : before.drawing.entities).filter((e) => e.kind === 'line' || e.kind === 'polyline').length
    const made = attempt(() => this.doc.edit('cleanUp', { chosen, value: Math.max(Math.hypot(b[2] - b[0], b[3] - b[1]) * 0.004, 1e-6) }, false))
    if (!made) return
    if (!made.length || !lines) return void message(tr('Drawing', 'المخطط'), tr('There are no straight lines to clean up here.', 'لا توجد خطوط مستقيمة لتنظيفها هنا.'))
    this.doc.remember(before.drawing)
    this.selection = new Set(chosen.length ? made : [])
    this.trim()
    toast(tr(`${lines} lines became ${made.length}: straightened, joined and meeting at the corners.`, `${lines} خطًا أصبحت ${made.length}: مستقيمة ومتصلة وتلتقي عند الأركان.`))
  }

  async newLayer() {
    const name = await askText(tr('New layer', 'طبقة جديدة'), '', tr('Layer name', 'اسم الطبقة'), tr('Add', 'إضافة'))
    if (!name) return
    attempt(() => this.doc.edit('addLayer', { layer: name }))
    this.layer = this.doc.d.layers.at(-1)?.id ?? this.layer
    this.bump()
  }

  // MARK: Drawing over the drawing

  draw = (ctx: CanvasRenderingContext2D, dpr: number, w: number, h: number, v: View) => {
    const { doc } = this, at = (p: Vec2) => toScreen(v, w, h, p)
    // The stairs the user made or changed
    if (doc.d.stairs?.length) {
      for (const x of doc.stairs().symbols) renderShapes(ctx, x.shapes, (px, py) => at(v2(px, py)), { color: '#a0622d', width: 1.4, scale: v.s })
    }
    if (this.selection.size) {
      const size = [...this.selection].join()
      if (this.highlight?.key !== doc.open || this.highlight.size !== size) this.highlight = { key: doc.open, size, path: chosenPath(doc.open, doc.paths, this.selection) }
      ctx.save()
      enter(ctx, dpr, w, h, v, doc.paths, this.moveDelta?.x ?? 0, this.moveDelta?.y ?? 0)
      ctx.strokeStyle = 'rgba(10,110,209,.9)'
      ctx.lineWidth = 3.5 / v.s
      ctx.lineCap = ctx.lineJoin = 'round'
      ctx.stroke(this.highlight.path)
      ctx.restore()
    }
    if (this.box) {
      const a = at(this.box.start), b = at(this.box.end), crossing = b.x < a.x
      const color = crossing ? '#1d8a3d' : '#0a6ed1'
      ctx.strokeStyle = color
      ctx.lineWidth = 1.5
      ctx.setLineDash(crossing ? [6, 4] : [])
      ctx.globalAlpha = 0.1
      ctx.fillStyle = color
      ctx.fillRect(a.x, a.y, b.x - a.x, b.y - a.y)
      ctx.globalAlpha = 1
      ctx.strokeRect(a.x, a.y, b.x - a.x, b.y - a.y)
      ctx.setLineDash([])
    }
    if (this.draft.length) {
      const pts = this.draft.map(at), last = pts[pts.length - 1], q = this.hover && at(this.hover)
      ctx.strokeStyle = ctx.fillStyle = '#e07800'
      ctx.lineWidth = 2
      if (q) {
        ctx.setLineDash([6, 4])
        ctx.beginPath()
        if (this.tool === 'rectangle') ctx.rect(last.x, last.y, q.x - last.x, q.y - last.y)
        else if (this.tool === 'circle') ctx.arc(last.x, last.y, Math.hypot(q.x - last.x, q.y - last.y), 0, 7)
        else {
          ctx.moveTo(last.x, last.y)
          ctx.lineTo(q.x, q.y)
        }
        ctx.stroke()
        ctx.setLineDash([])
        ctx.beginPath()
        ctx.arc(q.x, q.y, 4, 0, 7)
        ctx.fill()
        this.length(ctx, last, q)
      }
      for (const p of pts) {
        ctx.beginPath()
        ctx.arc(p.x, p.y, 5, 0, 7)
        ctx.fillStyle = '#fff'
        ctx.fill()
        ctx.stroke()
      }
    }
    if (this.stroke.length) {
      const pts = this.stroke.map(at), end = pts[pts.length - 1]
      ctx.lineCap = ctx.lineJoin = 'round'
      ctx.strokeStyle = 'rgba(215,0,21,.18)'
      ctx.lineWidth = this.brush * 2
      ctx.beginPath()
      pts.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)))
      ctx.stroke()
      ctx.strokeStyle = '#d70015'
      ctx.lineWidth = 1.5
      ctx.beginPath()
      ctx.arc(end.x, end.y, this.brush, 0, 7)
      ctx.stroke()
    }
    if (this.snapped) {
      const q = at(this.snapped)
      ctx.strokeStyle = '#e07800'
      ctx.lineWidth = 2.5
      ctx.strokeRect(q.x - 7, q.y - 7, 14, 14)
    }
  }

  /** The length of the piece being drawn, beside it */
  private length(ctx: CanvasRenderingContext2D, a: Vec2, b: Vec2) {
    const last = this.draft.at(-1), q = this.hover
    if (!last || !q || this.tool === 'rectangle') return
    const u = len(sub(q, last)), m = this.doc.d.metresPerUnit
    const value = m === undefined ? u.toFixed(1) : `${(u * m).toFixed(2)} ${tr('m', 'م')}`
    const mid = mul(add(a, b), 0.5)
    ctx.font = '600 13px "Segoe UI", sans-serif'
    ctx.textAlign = 'center'
    ctx.direction = isArabic ? 'rtl' : 'ltr'
    const w = ctx.measureText(value).width + 12
    ctx.fillStyle = 'rgba(255,255,255,.9)'
    ctx.fillRect(mid.x - w / 2, mid.y - 26, w, 20)
    ctx.fillStyle = '#b35f00'
    ctx.fillText(value, mid.x, mid.y - 11)
  }
}

// MARK: - The page

export function DrawingEditor({ doc, port, close }: { doc: DrawingDoc; port: ViewPort; close: () => void }) {
  const ed = useMemo(() => new Editor(doc, port), [])
  const rev = `${ed.rev.value}/${doc.rev.value}`
  const [opacity, setOpacity] = usePref('drawingEditor.pictureOpacity', 0.35)
  const wide = useWide()
  const done = () => {
    void doc.saveNow()
    close()
  }

  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement
      if (['INPUT', 'TEXTAREA', 'SELECT'].includes(t.tagName) || document.querySelector('.backdrop, .menuback')) return
      const mod = e.ctrlKey || e.metaKey, k = e.code.replace(/^Key/, '').toLowerCase()
      const commands: Record<string, () => void> = mod
        ? { z: () => (e.shiftKey ? ed.redo() : ed.undo()), y: () => ed.redo(), c: () => ed.copy(), x: () => ed.cut(), v: () => ed.paste(), d: () => ed.duplicate(), a: () => ed.selectAll(), digit0: () => port.fit() }
        : {
          delete: () => ed.remove(), backspace: () => ed.remove(), enter: () => ed.finish(),
          escape: () => { if (ed.draft.length || ed.box) ed.reset(); else { ed.selection.clear(); ed.bump() } },
          v: () => ed.setTool('select'), l: () => ed.setTool('line'), r: () => ed.setTool('rectangle'), c: () => ed.setTool('circle'), t: () => ed.setTool('text'), e: () => ed.setTool('erase'),
          o: () => toggle('ortho'), s: () => toggle('snap'),
        }
      const run = commands[k]
      if (!run) return
      e.preventDefault()
      run()
    }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  }, [])

  const toggle = (what: 'snap' | 'ortho') => {
    if (what === 'snap') ed.keep('snap', (ed.snapOn = !ed.snapOn))
    else ed.keep('ortho', (ed.orthoOn = !ed.orthoOn))
    ed.bump()
  }

  const layerMenu = (e: MouseEvent) => openMenu(e, [
    ...doc.d.layers.map((l) => ({ label: l.id, selected: l.id === ed.layer, action: () => { ed.layer = l.id; ed.bump() } })),
    { label: tr('New layer…', 'طبقة جديدة…'), icon: 'plus', action: () => void ed.newLayer() },
    { label: tr('All the layers…', 'كل الطبقات…'), icon: 'layers', action: () => openLayers(doc, { record: true }) },
  ])
  /** What can be done with one layer as a whole */
  const oneLayerMenu = (e: MouseEvent, id: string) => {
    const anchor = e
    openMenu(e, [
      { label: tr(`Show “${id}” only`, `إظهار «${id}» فقط`), icon: 'only', action: () => showOnlyLayer(doc, id) },
      { label: tr(`Hide “${id}” only`, `إخفاء «${id}» فقط`), icon: 'eyeOff', action: () => { ed.selection.clear(); hideOnlyLayer(doc, id); ed.bump() } },
      { label: tr('Show all the layers', 'إظهار كل الطبقات'), icon: 'eye', action: () => setLayerVisible(doc, null, true, true) },
      { label: tr('Move it into another layer…', 'نقلها إلى طبقة أخرى…'), icon: 'merge', action: () => moveLayer(doc, id, anchor, (to) => { if (ed.layer === id) ed.layer = to; ed.bump() }) },
    ])
  }
  const setCurrent = (id: string) => { ed.layer = id; ed.bump() }
  const chosenLayers = [...new Set(ed.chosen().map((x) => x.layer))]
  const pictureMenu = (e: MouseEvent) => openMenu(e, [0, 0.2, 0.35, 0.6, 1].map((v) => ({
    label: v === 0 ? tr('Hidden', 'مخفية') : `${Math.round(v * 100)}%`, selected: Math.abs(opacity - v) < 0.01, action: () => setOpacity(v),
  })))

  const action = (title: string, icon: string, act: (e: MouseEvent) => void, danger = false) => (
    <button class={cls('btn small', danger && 'danger')} onClick={act as any}><Icon name={icon} size={17} />{title}</button>
  )
  const typed = async () => {
    const out = await askLength(ed.tool === 'circle', doc.d.metresPerUnit !== undefined)
    if (!out) return
    const n = ed.draft.length
    const angle = out.degrees ?? (n >= 2 ? (Math.atan2(ed.draft[n - 1].y - ed.draft[n - 2].y, ed.draft[n - 1].x - ed.draft[n - 2].x) * 180) / Math.PI : 0)
    ed.addTyped(doc.d.metresPerUnit ? out.length / doc.d.metresPerUnit : out.length, angle)
  }
  const askAngle = async () => {
    const text = await askText(tr('Turn by an angle', 'تدوير بزاوية'), '', tr('Degrees, counter-clockwise', 'درجات، عكس عقارب الساعة'), tr('Turn', 'تدوير'))
    const v = text === null ? null : parseNumber(text)
    if (v !== null) ed.rotate(v)
  }

  return (
    <div class="page">
      <NavBar title={tr('Edit drawing', 'تحرير المخطط')} left={<button class="textbtn bold" onClick={done}>{tr('Done', 'تم')}</button>}
        right={<>
          <IconButton icon="undo" label={tr('Undo', 'تراجع')} disabled={!doc.canUndo} onClick={() => ed.undo()} />
          <IconButton icon="redo" label={tr('Redo', 'إعادة')} disabled={!doc.canRedo} onClick={() => ed.redo()} />
        </>} />
      <div class="work split">
       <div class="main">
        <div class="hintbar">
          <span class="grow">{hints[ed.tool]}</span>
        </div>
        <div class="stage">
          <DrawingCanvas open={doc.open} paths={doc.paths} port={port} rev={rev} underlay={doc.underlay} opacity={opacity} over={ed.draw}
            cursor={ed.tool === 'select' ? 'default' : 'crosshair'}
            onTap={(p, u) => ed.tap(p, u)} onDrag={(phase, p, u) => ed.drags(phase, p, u)} onHover={(p, u) => ed.pointer(p, u)} onSecondary={(p, u) => ed.secondary(p, u)} />
          <div class="floating tl">
            <button class={cls('btn small', ed.snapOn && 'on')} onClick={() => toggle('snap')}><Icon name="magnet" size={16} />{tr('Snap', 'التقاط')}</button>
            <button class={cls('btn small', ed.orthoOn && 'on')} onClick={() => toggle('ortho')}><Icon name="corner" size={16} />{tr('Ortho', 'تعامد')}</button>
            <button class="btn small" onClick={layerMenu as any}><span class="swatch" style={{ background: doc.color(ed.layer) }} /><bdi>{ed.layer}</bdi><Icon name="down" size={14} /></button>
          </div>
          <div class="floating tr">
            <IconButton icon="fit" label={tr('Fit to screen', 'ملء الشاشة')} onClick={() => port.fit()} />
            <IconButton icon="zoomIn" label={tr('Zoom in', 'تكبير')} onClick={() => port.zoom(1.4)} />
            <IconButton icon="zoomOut" label={tr('Zoom out', 'تصغير')} onClick={() => port.zoom(1 / 1.4)} />
            {!wide && <IconButton icon="layers" label={tr('Layers', 'الطبقات')} onClick={() => openLayers(doc, { record: true })} />}
            {doc.underlay && <IconButton icon="image" label={tr('Picture under the lines', 'الصورة تحت الخطوط')} onClick={pictureMenu} />}
          </div>
          {!wide && ed.selection.size > 0 && <div class="detailcard"><Details ed={ed} doc={doc} rev={rev} brief /></div>}
        </div>
        <div class="toolbar actionbar">
          {ed.tool === 'select' && (ed.selection.size === 0 ? (
            <>
              {action(tr('Select all', 'تحديد الكل'), 'square', () => ed.selectAll())}
              {clipboard.length > 0 && action(tr('Paste', 'لصق'), 'paste', () => ed.paste())}
              {action(tr('Clean up all lines', 'تنظيف كل الخطوط'), 'wand', () => void ed.cleanUp())}
            </>
          ) : (
            <>
              <b class="count">{tr(`${ed.selection.size} selected`, `${ed.selection.size} محدد`)}</b>
              {action(tr('Copy', 'نسخ'), 'copy', () => ed.copy())}
              {action(tr('Cut', 'قص'), 'cut', () => ed.cut())}
              {clipboard.length > 0 && action(tr('Paste', 'لصق'), 'paste', () => ed.paste())}
              {action(tr('Duplicate', 'تكرار'), 'duplicate', () => ed.duplicate())}
              {action(tr('Turn left 90°', 'تدوير يسار 90°'), 'rotateLeft', () => ed.rotate(90))}
              {action(tr('Turn right 90°', 'تدوير يمين 90°'), 'rotate', () => ed.rotate(-90))}
              {action(tr('Angle…', 'زاوية…'), 'rotate', () => void askAngle())}
              {ed.corner && action(tr('Join corner', 'وصل الركن'), 'corner', () => ed.edit('corner', { chosen: [...ed.selection] }))}
              {action(tr('Clean up', 'تنظيف'), 'wand', () => void ed.cleanUp())}
              {action(tr('To layer', 'إلى طبقة'), 'layers', (e) => openMenu(e, doc.d.layers.map((l) => ({ label: l.id, action: () => ed.toLayer(l.id) }))))}
              {chosenLayers.length === 1 && action(tr('Its layer', 'طبقته'), 'eye', (e) => oneLayerMenu(e, chosenLayers[0]))}
              {ed.selection.size > 2 && action(tr('Stairs', 'درج'), 'stairs', () => ed.makeStairs())}
              {action(tr('Delete', 'حذف'), 'trash', () => ed.remove(), true)}
              {action(tr('Deselect', 'إلغاء التحديد'), 'close', () => { ed.selection.clear(); ed.bump() })}
            </>
          ))}
          {(ed.tool === 'line' || ed.tool === 'rectangle' || ed.tool === 'circle') && (ed.draft.length === 0
            ? <span class="secondary">{ed.tool === 'line' ? tr('Tap the first point', 'اضغط النقطة الأولى') : ed.tool === 'circle' ? tr('Tap the centre', 'اضغط المركز') : tr('Tap the first corner', 'اضغط الركن الأول')}</span>
            : (
              <>
                {ed.tool === 'line' && action(tr('Finish', 'إنهاء'), 'check', () => ed.reset())}
                {ed.tool === 'line' && ed.draft.length >= 3 && action(tr('Close', 'إغلاق'), 'rect', () => ed.closeLine())}
                {ed.tool !== 'rectangle' && action(ed.tool === 'circle' ? tr('Radius…', 'نصف القطر…') : tr('Length…', 'الطول…'), 'ruler', () => void typed())}
                {action(tr('Cancel', 'إلغاء'), 'close', () => ed.reset())}
              </>
            ))}
          {ed.tool === 'text' && <span class="secondary">{hints.text}</span>}
          {ed.tool === 'erase' && (
            <>
              <div style={{ minWidth: '190px' }}><Segmented small value={ed.eraseWhole ? 1 : 0} options={[[0, tr('Parts', 'أجزاء')], [1, tr('Whole lines', 'خطوط كاملة')]]} onChange={(v) => { ed.keep('eraseWhole', (ed.eraseWhole = v === 1)); ed.bump() }} /></div>
              <span class="dot" style={{ '--d': '7px' } as any} />
              <input type="range" min={6} max={60} value={ed.brush} style={{ width: '150px' }} aria-label={tr('Eraser size', 'حجم الممحاة')} onInput={(e) => { ed.keep('brush', (ed.brush = Number(e.currentTarget.value))); ed.bump() }} />
              <span class="dot" style={{ '--d': '18px' } as any} />
            </>
          )}
        </div>
        <div class="toolbar bottom tools">
          {tools.map(([t, icon, title]) => <button key={t} class={cls('toolbtn', ed.tool === t && 'on')} onClick={() => ed.setTool(t)}><Icon name={icon} size={21} /><span>{title}</span></button>)}
        </div>
       </div>
       {wide && (
         <div class="dock editside">
           {ed.selection.size > 0 && <Details ed={ed} doc={doc} rev={rev} />}
           <div>
             <div class="head">
               <span style={{ color: 'var(--tint)' }}><Icon name="layers" /></span>
               <div class="t"><b>{tr('Layers', 'الطبقات')}</b></div>
               <IconButton icon="plus" label={tr('New layer…', 'طبقة جديدة…')} onClick={() => void ed.newLayer()} />
               <button class="textbtn" onClick={() => setLayerVisible(doc, null, true, true)}>{tr('Show all', 'إظهار الكل')}</button>
             </div>
             <span class="note">{tr('New lines go on the marked one', 'الخطوط الجديدة تُرسم على الطبقة المميزة')}</span>
             <LayerRows doc={doc} record current={ed.layer} onCurrent={setCurrent} />
           </div>
         </div>
       )}
      </div>
    </div>
  )
}

/** Everything known about what is chosen, and its layer */
function Details({ ed, doc, rev, brief }: { ed: Editor; doc: DrawingDoc; rev: string; brief?: boolean }) {
  const [open, setOpen] = useState(!brief)
  const chosen = ed.chosen()
  const rows = useMemo(() => attempt(() => doc.details([...ed.selection])) ?? [], [rev])
  const layers = [...new Set(chosen.map((e) => e.layer))]
  const one = chosen.length === 1 ? chosen[0] : undefined
  const titles = [tr('Type', 'النوع'), tr('Layer', 'الطبقة')]
  const rest = rows.filter((r) => !titles.includes(r.title))
  const title = one ? rows[0]?.value ?? '' : tr(`${chosen.length} selected`, `${chosen.length} محدد`)
  const visible = open ? rest : rest.slice(0, 2)
  return (
    <div class="details">
      <button class="head" onClick={() => brief && setOpen(!open)} aria-expanded={brief ? open : undefined}>
        <span class="t"><b>{title}</b><small><bdi>{layers.join('، ')}</bdi></small></span>
        {brief && <Icon name={open ? 'down' : 'up'} size={18} />}
      </button>
      <dl>{visible.map((r) => <div key={r.title}><dt>{r.title}</dt><dd><bdi>{r.value}</bdi></dd></div>)}</dl>
      {open && <>
        <Select label={tr('Layer', 'الطبقة')} value={layers.length === 1 ? layers[0] : ''} options={[...(layers.length === 1 ? [] : [['', tr('Several', 'عدة طبقات')] as [string, string]]), ...doc.d.layers.map((l): [string, string] => [l.id, l.id])]} onChange={(l) => { if (l) ed.toLayer(l) }} />
        {one?.kind === 'text' && <button class="btn small" onClick={() => void ed.changeText()}><Icon name="text" size={17} />{tr('Change the text', 'تعديل النص')}</button>}
        {layers.length === 1 && (
          <div class="hrow">
            <button class="btn small" onClick={() => showOnlyLayer(doc, layers[0])}><Icon name="only" size={16} />{tr('Its layer only', 'طبقته فقط')}</button>
            <button class="btn small" onClick={() => { ed.selection.clear(); setLayerVisible(doc, layers[0], false, true); ed.bump() }}><Icon name="eyeOff" size={16} />{tr('Hide its layer', 'إخفاء طبقته')}</button>
            <button class="btn small" onClick={() => setLayerVisible(doc, null, true, true)}><Icon name="eye" size={16} />{tr('Show all', 'إظهار الكل')}</button>
          </div>
        )}
      </>}
    </div>
  )
}

/** A typed length (and angle, for lines) */
function askLength(circle: boolean, metres: boolean): Promise<{ length: number; degrees: number | null } | null> {
  return new Promise((resolve) => {
    let out: { length: number; degrees: number | null } | null = null
    openSheet((close) => <LengthSheet circle={circle} metres={metres} close={close} done={(v) => { out = v; close() }} />, () => resolve(out))
  })
}

function LengthSheet({ circle, metres, close, done }: { circle: boolean; metres: boolean; close: () => void; done: (v: { length: number; degrees: number | null }) => void }) {
  const [length, setLength] = useState('')
  const [angle, setAngle] = useState('')
  const value = parseNumber(length)
  const ok = value !== null && value > 0
  const submit = () => { if (ok) done({ length: value, degrees: parseNumber(angle) }) }
  const unitWord = metres ? tr('metres', 'متر') : tr('drawing units', 'وحدات الرسم')
  return (
    <Sheet title={circle ? tr('Radius', 'نصف القطر') : tr('Length and angle', 'الطول والزاوية')} close={close} left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>}
      right={<button class="textbtn bold" disabled={!ok} onClick={submit}>{tr('Draw', 'ارسم')}</button>}>
      <form class="group" onSubmit={(e) => { e.preventDefault(); submit() }}>
        <div class="card">
          <TextRow ltr label={`${circle ? tr('Radius', 'نصف القطر') : tr('Length', 'الطول')} (${unitWord})`} value={length} onChange={setLength} placeholder="3.25" />
          {!circle && <TextRow ltr label={tr('Angle in degrees (0 = right, 90 = up)', 'الزاوية بالدرجات (0 = يمين، 90 = أعلى)')} value={angle} onChange={setAngle} placeholder="0" />}
        </div>
        <button type="submit" hidden />
      </form>
    </Sheet>
  )
}
