// One wall seen from inside its room: tap to add with the rules, drag an element to move it, or nudge it by the centimetre
import { useEffect, useRef, useState } from 'preact/hooks'
import { call, catalog, itemType } from './core'
import { itemColor, ItemPalette, ItemRuns, openItem, placeItem, StatusPicker, deleteItem } from './forms'
import { cm, isArabic, tr, unit } from './i18n'
import type { Item, Status } from './model'
import { uiFont } from './shapes'
import type { Session } from './state'
import { TradeBar } from './takeoff'
import { attempt, Badge, Icon, IconButton, NavBar, RepeatButton, toast } from './ui'

interface Part { round: boolean; x: number; z: number; w: number; h: number; color: string; opacity: number }
interface Face {
  id: string; length: number; height: number; rightSign: number
  openings: { id: string; kind: string; x: number; w: number; sill: number; h: number }[]
  items: { id: string; x: number; z: number; w: number; h: number; color: string; trade: string; parts: Part[] }[]
}
interface Layout { x: number; y: number; s: number }

export const wallItems = (trade: string) => catalog.items.filter((i) => i.trade === trade && i.mount === 'wall')

export function WallElevation({ session: s, wallId: first, trade, setTrade, typeId, setType, status, setStatus, close }: {
  session: Session; wallId: string; trade: string; setTrade: (t: string) => void; typeId: string; setType: (id: string) => void
  status: Status; setStatus: (v: Status) => void; close: () => void
}) {
  const rev = s.rev.value
  const [wallId, setWall] = useState(first)
  const [selected, setSelected] = useState<string | null>(null)
  const canvas = useRef<HTMLCanvasElement>(null)
  const drag = useRef<{ id?: string; x: number; y: number; dx: number; dy: number; moved: boolean } | null>(null)
  const wall = s.plan.walls.find((w) => w.id === wallId)
  const face = wall ? attempt(() => call<Face>('elevation', { id: wallId })) : null
  const rooms = wall?.roomIds[0]
  const around = s.plan.walls.filter((w) => !rooms || w.roomIds.includes(rooms))
  const walls = around.length ? around : s.plan.walls
  const index = Math.max(0, walls.findIndex((w) => w.id === wallId))
  const item = s.design.items.find((i) => i.id === selected && i.wallId === wallId)
  const roomName = s.plan.rooms.find((r) => r.id === rooms)?.name

  useEffect(() => { if (!wall) close() }, [rev])
  // A wall element of the trade to place
  useEffect(() => {
    const t = itemType(typeId)
    if (t.mount !== 'wall' || t.trade !== trade) {
      const next = wallItems(trade)[0]
      if (next) setType(next.id)
      else setTrade('electrical')
    }
  }, [trade, typeId])

  const layout = (w: number, h: number): Layout => {
    const scale = Math.max(1, Math.min((w - 64) / Math.max(face!.length, 0.01), (h - 84) / Math.max(face!.height, 0.01)))
    return { s: scale, x: (w - face!.length * scale) / 2, y: (h + face!.height * scale) / 2 + 4 }
  }
  const groupOf = (id?: string) => s.design.items.find((i) => i.id === id)?.groupId
  /** Where an element is drawn, a drag in progress included */
  const shown = (f: Face['items'][number], l: Layout) => {
    const d = drag.current
    let x = l.x + f.x * l.s, y = l.y - f.z * l.s
    if (d?.moved && d.id && (d.id === f.id || (groupOf(d.id) && groupOf(d.id) === groupOf(f.id)))) {
      x += d.dx
      y += d.dy
    }
    return { x, y }
  }

  const draw = () => {
    const el = canvas.current
    if (!el || !face) return
    const w = el.clientWidth, h = el.clientHeight, ratio = Math.min(devicePixelRatio || 1, 2.5)
    if (!w || !h) return
    if (el.width !== Math.round(w * ratio) || el.height !== Math.round(h * ratio)) {
      el.width = Math.round(w * ratio)
      el.height = Math.round(h * ratio)
    }
    const ctx = el.getContext('2d')!
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0)
    ctx.direction = isArabic ? 'rtl' : 'ltr'
    ctx.textAlign = 'center'
    ctx.textBaseline = 'middle'
    ctx.fillStyle = '#fff'
    ctx.fillRect(0, 0, w, h)
    const l = layout(w, h), top = l.y - face.height * l.s, wide = face.length * l.s
    const say = (t: string, x: number, y: number, size: number, color: string, bold = false) => {
      ctx.font = `${bold ? 700 : 400} ${size}px ${uiFont}`
      ctx.fillStyle = color
      ctx.fillText(t, x, y)
    }
    ctx.fillStyle = '#f5f5f5'
    ctx.fillRect(l.x, top, wide, face.height * l.s)
    ctx.strokeStyle = '#8e8e93'
    ctx.lineWidth = 2
    ctx.strokeRect(l.x, top, wide, face.height * l.s)
    ctx.strokeStyle = '#222'
    ctx.lineWidth = 3
    ctx.beginPath()
    ctx.moveTo(l.x - 12, l.y)
    ctx.lineTo(l.x + wide + 12, l.y)
    ctx.stroke()
    for (const o of face.openings) {
      const x = l.x + o.x * l.s, y = l.y - (o.sill + o.h) * l.s
      ctx.fillStyle = o.kind === 'window' ? 'rgba(50,173,230,.18)' : 'rgba(162,132,94,.18)'
      ctx.fillRect(x, y, o.w * l.s, o.h * l.s)
      ctx.strokeStyle = '#8e8e93'
      ctx.lineWidth = 1
      ctx.strokeRect(x, y, o.w * l.s, o.h * l.s)
      say(o.kind === 'window' ? tr('Window', 'شباك') : o.kind === 'door' ? tr('Door', 'باب') : tr('Opening', 'فتحة'), x + (o.w * l.s) / 2, y + 11, 11, '#666')
    }
    const order = [...face.items].sort((a, b) => Number(a.trade === trade) - Number(b.trade === trade))
    for (const f of order) {
      const c = shown(f, l), focus = f.trade === trade, it = s.design.items.find((i) => i.id === f.id)
      const largest = Math.max(f.w, f.h) * l.s, k = l.s * (largest < 22 ? 22 / Math.max(largest, 1) : 1)
      ctx.globalAlpha = focus ? 1 : 0.35
      for (const p of f.parts) {
        const pw = p.w * k, ph = p.h * k
        if (pw < 0.3 && ph < 0.3) continue
        ctx.beginPath()
        if (p.round) ctx.ellipse(c.x + p.x * k + pw / 2, c.y - p.z * k + ph / 2, pw / 2, ph / 2, 0, 0, Math.PI * 2)
        else ctx.rect(c.x + p.x * k, c.y - p.z * k, pw, ph)
        ctx.globalAlpha = (focus ? 1 : 0.35) * p.opacity
        ctx.fillStyle = p.color
        ctx.fill()
        ctx.globalAlpha = focus ? 1 : 0.35
        ctx.strokeStyle = 'rgba(0,0,0,.35)'
        ctx.lineWidth = 0.6
        ctx.stroke()
      }
      const bw = Math.max(f.w * l.s, 22), bh = Math.max(f.h * l.s, 22)
      if (f.id === selected || it?.status === 'existing') {
        ctx.beginPath()
        ctx.roundRect(c.x - bw / 2 - 3, c.y - bh / 2 - 3, bw + 6, bh + 6, 5)
        ctx.strokeStyle = f.color
        ctx.lineWidth = f.id === selected ? 2.5 : 1.2
        ctx.setLineDash(it?.status === 'existing' ? [4, 3] : [])
        ctx.stroke()
        ctx.setLineDash([])
      }
      if (focus && it) say(it.code, c.x, c.y + bh / 2 + 9, 9, '#666')
      ctx.globalAlpha = 1
    }
    const chosen = face.items.find((f) => f.id === selected)
    if (chosen) {
      const c = shown(chosen, l)
      ctx.strokeStyle = '#007aff'
      ctx.lineWidth = 1
      ctx.setLineDash([4, 3])
      ctx.beginPath()
      ctx.moveTo(l.x, c.y)
      ctx.lineTo(c.x, c.y)
      ctx.lineTo(c.x, l.y)
      ctx.stroke()
      ctx.setLineDash([])
      say(cm((c.x - l.x) / l.s), (l.x + c.x) / 2, c.y - 9, 12, '#007aff', true)
      say(cm((l.y - c.y) / l.s), c.x + 18, (c.y + l.y) / 2, 12, '#007aff', true)
    }
    say(`${cm(face.length)} ${unit.cm}`, l.x + wide / 2, l.y + 18, 13, '#666')
    say(cm(face.height), l.x - 22, (top + l.y) / 2, 13, '#666')
    say(tr('Left', 'يسار'), l.x + 18, top - 12, 11, '#666')
    say(tr('Right', 'يمين'), l.x + wide - 18, top - 12, 11, '#666')
  }

  const latest = useRef({ draw })
  latest.current = { draw }
  useEffect(draw)
  useEffect(() => {
    const el = canvas.current
    if (!el) return
    const size = new ResizeObserver(() => latest.current.draw())
    size.observe(el)
    return () => size.disconnect()
  }, [])

  const shift = (id: string, along: number, up: number) => attempt(() => s.call('item.shift', { id, along, up }))
  const at = (e: PointerEvent) => {
    const r = canvas.current!.getBoundingClientRect()
    return { x: e.clientX - r.left, y: e.clientY - r.top }
  }
  const hit = (x: number, y: number, l: Layout) => {
    let best = Infinity, id: string | undefined
    for (const f of face!.items) {
      if (f.trade !== trade) continue
      const c = { x: l.x + f.x * l.s, y: l.y - f.z * l.s }, d = Math.hypot(c.x - x, c.y - y)
      const inside = Math.abs(c.x - x) <= Math.max(11, (f.w * l.s) / 2) && Math.abs(c.y - y) <= Math.max(11, (f.h * l.s) / 2)
      if ((d <= 26 || inside) && d < best) {
        best = d
        id = f.id
      }
    }
    return id
  }
  const down = (e: PointerEvent) => {
    if (!face || e.button !== 0) return
    canvas.current!.setPointerCapture(e.pointerId)
    const p = at(e), id = hit(p.x, p.y, layout(canvas.current!.clientWidth, canvas.current!.clientHeight))
    drag.current = { id, x: p.x, y: p.y, dx: 0, dy: 0, moved: false }
    if (id) setSelected(id)
  }
  const move = (e: PointerEvent) => {
    const d = drag.current
    if (!d) return
    const p = at(e)
    d.dx = p.x - d.x
    d.dy = p.y - d.y
    if (Math.hypot(d.dx, d.dy) > 6) d.moved = true
    if (d.moved && d.id) draw()
  }
  const up = (e: PointerEvent) => {
    const d = drag.current
    drag.current = null
    if (!d || !face) return
    const l = layout(canvas.current!.clientWidth, canvas.current!.clientHeight)
    if (d.moved) {
      if (d.id && e.type === 'pointerup') shift(d.id, d.dx / l.s, -d.dy / l.s)
      draw()
    } else if (!d.id && e.type === 'pointerup') tap(d.x, d.y, l)
  }
  const tap = (x: number, y: number, l: Layout) => {
    const left = (x - l.x) / l.s, z = (l.y - y) / l.s, edge = 10 / l.s
    if (left < -edge || left > face!.length + edge || z < -edge || z > face!.height + edge) return setSelected(null)
    void placeItem(s, 'place.wall', {
      typeId, status, wallId, fromLeft: Math.min(Math.max(left, 0), face!.length), height: Math.min(Math.max(z, 0), face!.height), source: 'elevation',
    }).then((i) => { if (i) setSelected(i.id) })
  }
  const duplicate = (i: Item) => {
    const made = attempt(() => s.call<Item[]>('item.duplicate', { id: i.id }))
    if (!made?.length) return
    setSelected(made[0].id)
    const codes = made.map((x) => x.code).join(' + ')
    toast(tr(`Copied beside it: ${codes}`, `تم النسخ بجانبه: ${codes}`))
  }
  const goTo = (i: number) => {
    const n = walls.length
    if (!n) return
    setSelected(null)
    setWall(walls[((i % n) + n) % n].id)
  }
  const f = face?.items.find((x) => x.id === selected)
  return (
    <div class="page">
      <NavBar title={[roomName, tr(`Wall ${wallId}`, `حائط ${wallId}`)].filter(Boolean).join(' · ')} back={close}
        right={<>
          <IconButton icon="undo" label={tr('Undo', 'تراجع')} disabled={!s.canUndo} onClick={() => s.undo()} />
          <IconButton icon="redo" label={tr('Redo', 'إعادة')} disabled={!s.canRedo} onClick={() => s.redo()} />
        </>} />
      <div class="tradebar"><TradeBar value={trade} onChange={(t) => { if (wallItems(t).length) setTrade(t) }} counts={{}} /></div>
      <div class="toolbar"><div style={{ minWidth: '210px' }}><StatusPicker value={status} onChange={setStatus} /></div><span class="note grow">{tr('Tap the wall to add · drag an element to move it', 'اضغط على الحائط للإضافة · اسحب العنصر لنقله')}</span></div>
      <ItemPalette trade={trade} value={typeId} onChange={setType} mounts={['wall']} />
      <div class="stage"><canvas ref={canvas} class="elevation" onPointerDown={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up} /></div>
      {item && f && (
        <div class="dock">
          <div class="head">
            <span style={{ color: itemColor(item) }}><Icon name="target" size={20} /></span>
            <div class="t"><b>{item.code} · {itemType(item.typeId).title} <Badge color={itemColor(item)}>{catalog.statuses.find((x) => x.id === item.status)?.title}</Badge></b>
              <small>{tr(`From left ${cm(f.x)} cm · height ${cm(f.z)} cm`, `من اليسار ${cm(f.x)} سم · ارتفاع ${cm(f.z)} سم`)}</small></div>
            <IconButton icon="sliders" label={tr('Edit', 'تعديل')} onClick={() => openItem(s, item)} />
            <IconButton icon="duplicate" label={tr('Duplicate beside', 'نسخة بجانبه')} onClick={() => duplicate(item)} />
            <IconButton icon="trash" label={tr('Delete', 'حذف')} onClick={() => void deleteItem(s, item.id).then((ok) => { if (ok) setSelected(null) })} />
          </div>
          <div class="hrow nowrap" dir="ltr">
            {([['left', -0.01, 0], ['right', 0.01, 0], ['down', 0, -0.01], ['up', 0, 0.01]] as [string, number, number][]).map(([icon, a, u]) => (
              <RepeatButton key={icon} icon={icon} class="wide-rep" label={tr('Move 1 cm', 'تحريك ١ سم')} onPress={() => shift(item.id, a, u)} />
            ))}
          </div>
          <ItemRuns session={s} item={item} />
        </div>
      )}
      <div class="toolbar bottom" dir="ltr">
        <button class="btn small" onClick={() => goTo(index - 1)}><Icon name="chevronLeft" size={17} />{tr('Previous wall', 'الحائط السابق')}</button>
        <span class="grow note" style={{ textAlign: 'center' }}>{index + 1} / {walls.length}</span>
        <button class="btn small" onClick={() => goTo(index + 1)}>{tr('Next wall', 'الحائط التالي')}<Icon name="chevronRight" size={17} /></button>
      </div>
    </div>
  )
}
