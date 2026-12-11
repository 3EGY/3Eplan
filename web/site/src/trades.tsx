// One editor for every trade: choose the trade, pick an element and tap the plan (as the app's TradeEditor)
import { useEffect, useMemo, useState } from 'preact/hooks'
import { call, catalog, itemType, layerColor, layerTrade, tradeInfo } from './core'
import { WallElevation } from './elevation'
import { openExport } from './exports'
import { deleteItem, itemColor, ItemPalette, ItemRuns, layerTitle, layRuns, openFinishes, openItem, openItemPicker, openLights, openRun, openRuns, placeItem, runInfos, StatusPicker } from './forms'
import { scanMessage } from './home'
import { cm, meters, tr, unit } from './i18n'
import { LightButton } from './lamps'
import { LinkButton, LinkLine } from './links'
import type { Item, Route, Status, Vec2, Wall } from './model'
import { pointInPolygon, segmentDistance, sub, v2 } from './model'
import { PlanView, zoomPlan } from './plan2d'
import { openTradeSettings } from './settings'
import { SymbolIcon } from './shapes'
import type { Session } from './state'
import { go } from './state'
import { openTakeoff, TradeBar } from './takeoff'
import { attempt, Badge, cls, Icon, IconButton, NavBar, openMenu, openSheet, Row, Section, Select, Sheet, toast, Toggle, usePref, useWide } from './ui'

type Mode = 'select' | 'add' | 'wall' | 'route'
const modeInfo: Record<Mode, [string, string]> = {
  select: ['pointer', tr('Select', 'تحديد')], add: ['plusCircle', tr('Add', 'إضافة')],
  wall: ['panel', tr('Wall view', 'واجهة حائط')], route: ['waypoints', tr('Runs', 'تمديدات')],
}

const allLayers = () => new Set(catalog.layers.map((l) => l.id))

export function TradeEditor({ session: s, trade: wanted }: { session: Session; trade: string }) {
  const rev = s.rev.value
  s.saved.value
  const trade = catalog.trades.some((t) => t.id === wanted) ? wanted : 'electrical'
  const info = tradeInfo(trade)
  const places = info.placesItems !== false
  const routable = info.layers ?? []
  const [types, setTypes] = useState<Record<string, string>>({})
  const typeId = types[trade] ?? catalog.items.find((i) => i.trade === trade)?.id ?? 'el.so1'
  const [status, setStatus] = useState<Status>('proposed')
  const [chosenMode, setMode] = useState<Mode>('add')
  const modes: Mode[] = routable.length ? ['select', 'add', 'wall', 'route'] : ['select', 'add', 'wall']
  const mode = modes.includes(chosenMode) ? chosenMode : 'add'
  const [layers, setLayers] = useState(allLayers)
  const [selectedId, setSelected] = useState<string | null>(null)
  const [movingId, setMoving] = useState<string | null>(null)
  const [copyingId, setCopying] = useState<string | null>(null)
  const [routeLayer, setRouteLayer] = useState('')
  const layer = routable.includes(routeLayer) ? routeLayer : routable[0] ?? ''
  const [start, setStart] = useState<string | null>(null)
  const [bends, setBends] = useState<Vec2[]>([])
  const [orthogonal, setOrthogonal] = usePref('runs90', false)
  const [gridMM, setGrid] = usePref('gridMM', 0)
  const [elevation, setElevation] = useState<string | null>(null)
  const grid = gridMM / 1000
  const wide = useWide()

  const byId = (id: string | null) => (id ? s.design.items.find((i) => i.id === id) : undefined)
  const selected = byId(selectedId), moving = byId(movingId), copying = byId(copyingId)
  const items = s.design.items.filter((i) => itemType(i.typeId).trade === trade)
  const counts = Object.fromEntries(catalog.trades.map((t) => [t.id, t.id === 'finishes' ? s.design.finishes.length : s.design.items.filter((i) => itemType(i.typeId).trade === t.id).length]))
  const clearRun = () => { setStart(null); setBends([]) }
  const clear = () => { clearRun(); setMoving(null); setSelected(null) }

  useEffect(clear, [trade])
  useEffect(() => { clear(); setCopying(null) }, [mode])
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement
      if (/INPUT|TEXTAREA|SELECT/.test(t.tagName) || document.querySelector('.backdrop')) return
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'z') {
        e.preventDefault()
        if (e.shiftKey) s.redo()
        else s.undo()
      } else if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'y') {
        e.preventDefault()
        s.redo()
      } else if (e.key === 'Escape') {
        clear()
        setCopying(null)
      } else if (e.key === 'Delete' && selectedId) void deleteItem(s, selectedId).then((ok) => { if (ok) setSelected(null) })
    }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  }, [s, selectedId])

  const setType = (id: string) => setTypes((x) => ({ ...x, [itemType(id).trade ?? trade]: id }))
  const openTrade = (t: string) => go(`/p/${s.project.id}/trades/${t}`, true)
  const pickAny = () => openItemPicker({
    trade: places ? trade : 'electrical', status, onStatus: setStatus,
    onPick: (t, id) => {
      setTypes((x) => ({ ...x, [t]: id }))
      setMode('add')
      if (t !== trade) openTrade(t)
    },
  })

  // MARK: Taps

  const tap = (p: Vec2, tolerance: number) => {
    const at = { x: p.x, y: p.y, tolerance, grid }
    if (moving) {
      const out = attempt(() => s.call<{ code: string }>('item.move', { id: moving.id, ...at }))
      if (!out) return
      setMoving(null)
      setSelected(moving.id)
      return toast(tr(`${out.code} moved`, `تم نقل ${out.code}`))
    }
    if (copying) {
      const codes = attempt(() => s.call<string[]>('item.copy', { id: copying.id, ...at }))?.join(' + ')
      if (codes) toast(tr(`Copied: ${codes}`, `تم النسخ: ${codes}`))
      return
    }
    if (!places) {
      const room = s.plan.rooms.find((r) => pointInPolygon(p, r.floorPolygon))
      if (room) openFinishes(s, room)
      else toast(tr('Tap inside a room', 'اضغط داخل إحدى الغرف'), true)
      return
    }
    switch (mode) {
      case 'select': {
        const hit = hitItem(p, tolerance, items.filter((i) => i.layer === 'none' || layers.has(i.layer)))
        if (hit) return setSelected(hit.id)
        const id = attempt(() => call<{ id?: string | null }>('run.hit', { x: p.x, y: p.y, tolerance, trade, layers: [...layers] }))?.id
        const run = id && s.design.routes.find((r) => r.id === id)
        if (run) return void openRun(s, run)
        return setSelected(null)
      }
      case 'add': {
        const wall = itemType(typeId).mount === 'wall'
        void placeItem(s, wall ? 'place.wall' : 'place.free', { typeId, status, ...at }).then((i) => { if (i) setSelected(i.id) })
        return
      }
      case 'wall': {
        const w = nearestWall(s.plan.walls, p, Math.max(tolerance * 2, 0.35))
        if (w) setElevation(w.id)
        else toast(tr('Tap on a wall', 'اضغط على أحد الحوائط'), true)
        return
      }
      case 'route': {
        const out = attempt(() => call<{ start?: string; bend?: Vec2; route?: Route }>('run.tap', { x: p.x, y: p.y, tolerance, grid, trade, layer, ...(start ? { startId: start } : {}), bends, orthogonal }))
        if (out?.route) openRun(s, out.route, clearRun)
        else if (out?.start) setStart(out.start)
        else if (out?.bend) setBends([...bends, out.bend])
      }
    }
  }

  const draft = useMemo(() => {
    const a = byId(start)
    if (!a) return undefined
    return attempt(() => call<Vec2[]>('run.path', { points: [v2(a.position.x, a.position.y), ...bends], orthogonal })) ?? undefined
  }, [start, bends, orthogonal, rev])

  const length = useMemo(() => {
    const mine = new Set(s.design.routes.filter((r) => layerTrade(r.layer) === trade).map((r) => r.id))
    return mine.size ? runInfos().filter((r) => mine.has(r.id)).reduce((t, r) => t + r.total, 0) : 0
  }, [rev, trade])

  if (elevation) {
    return <WallElevation session={s} wallId={elevation} trade={trade} setTrade={openTrade} typeId={typeId} setType={setType} status={status} setStatus={setStatus} close={() => setElevation(null)} />
  }

  const type = itemType(typeId)
  const hint = !places ? null : mode === 'select' ? tr('Tap an element to edit, move or delete it', 'اضغط على عنصر لتعديله أو نقله أو حذفه')
    : mode === 'add' ? type.mount === 'wall'
      ? tr(`Tap near a wall: ${type.title} is placed with the standard height and rules`, `اضغط بجوار الحائط: يوضع ${type.title} بالارتفاع القياسي والقواعد تلقائيًا`)
      : type.mount === 'ceiling' ? tr(`Tap inside a room to place ${type.title} on the ceiling`, `اضغط داخل الغرفة لوضع ${type.title} في السقف`)
        : tr(`Tap inside a room to place ${type.title}`, `اضغط داخل الغرفة لوضع ${type.title}`)
      : mode === 'wall' ? tr('Tap a wall to open it as seen from inside the room', 'اضغط على حائط لفتحه كما تراه من داخل الغرفة')
        : start ? tr('Tap bends, then the end element', 'اضغط على نقاط الانحناء ثم عنصر النهاية') : tr('Tap the start element (panel, tank or point)', 'اضغط على عنصر البداية (لوحة أو خزان أو نقطة)')
  const plate = copying?.groupId ? s.design.items.filter((i) => i.groupId === copying.groupId).length : 1

  const layersSheet = () => openSheet((close) => <LayersSheet layers={layers} onChange={setLayers} close={close} />)
  const gridMenu = (e: MouseEvent) => openMenu(e, [0, 50, 100, 250, 500].map((mm) => ({ label: mm ? `${mm / 10} ${unit.cm}` : tr('Snap off', 'بدون شبكة'), selected: gridMM === mm, action: () => setGrid(mm) })))

  const card = selected && !moving && !copying ? (
          <ItemCard s={s} item={selected} close={() => setSelected(null)}
            move={() => { setMoving(selected.id); toast(tr('Tap the new position', 'اضغط على المكان الجديد')) }}
            copy={() => { setSelected(null); setCopying(selected.id); toast(tr('Tap where the copy goes. Repeat for more copies, then tap Done.', 'اضغط مكان النسخة. كرر لعمل نسخ أكثر ثم اضغط تم.')) }}
            wall={() => setElevation(selected.wallId!)} />
  ) : null
  const runTools = (
          <div class="toolbar">
            <Select value={layer} disabled={!!start} options={routable.map((l) => [l, layerTitle(l)])} onChange={setRouteLayer} />
            <button class={cls('btn', 'small', orthogonal && 'on')} onClick={() => setOrthogonal(!orthogonal)}><Icon name="corner" size={16} />90°</button>
            <span class="grow" />
            {start ? <>
              <button class="btn small" onClick={() => (bends.length ? setBends(bends.slice(0, -1)) : clearRun())} aria-label={tr('Undo the last point', 'تراجع عن آخر نقطة')}><Icon name="undo" size={16} /></button>
              <button class="btn small" onClick={clearRun}>{tr('Clear', 'مسح')}</button>
            </> : <>
              <button class="btn small primary" onClick={() => { layRuns(s, trade); setLayers(new Set([...layers, ...routable])) }}><Icon name="wand" size={16} />{tr('Auto', 'تلقائي')}</button>
              <button class="btn small" onClick={() => openRuns(s, trade, () => { setMode('route'); clearRun() })}><Icon name="list" size={16} />{tr('List', 'القائمة')}</button>
            </>}
          </div>
  )
  const addTools = <>
    <div class="toolbar"><div style={{ minWidth: '210px' }}><StatusPicker value={status} onChange={setStatus} /></div><span class="grow" /><button class="btn small" onClick={pickAny}><Icon name="panel" size={16} />{tr('All', 'الكل')}</button></div>
    <ItemPalette key={trade} trade={trade} value={typeId} onChange={setType} />
  </>

  return (
    <div class="page">
      <NavBar title={tr('Trades', 'التخصصات')} back={() => go(`/p/${s.project.id}`)} right={<>
        <IconButton icon="undo" label={tr('Undo', 'تراجع')} disabled={!s.canUndo} onClick={() => { s.undo(); clear() }} />
        <IconButton icon="redo" label={tr('Redo', 'إعادة')} disabled={!s.canRedo} onClick={() => { s.redo(); clear() }} />
        <IconButton icon="more" label={tr('More', 'المزيد')} onClick={(e) => {
          const anchor = e
          openMenu(e, [
            trade === 'electrical' && { label: tr('Lighting layout', 'توزيع الإنارة'), icon: 'light', action: () => openLights(s) },
            { label: tr('Layers', 'الطبقات'), icon: 'layers', action: layersSheet },
            { label: tr('Grid', 'الشبكة'), icon: 'grid', action: () => gridMenu(anchor) },
            { label: tr('Settings', 'الإعدادات'), icon: 'sliders', action: () => openTradeSettings(trade) },
            { label: tr('Export center', 'مركز التصدير'), icon: 'share', action: () => openExport(s) },
          ])
        }} />
      </>} />
      <div class="tradebar"><TradeBar value={trade} onChange={openTrade} counts={counts} /></div>
      {!places ? (
        <div class="hintbar"><Icon name="hand" size={17} /><span>{tr('Tap a room to choose its wall, ceiling and floor finishes', 'اضغط على أي غرفة لاختيار تشطيب الحوائط والسقف والأرضية')}</span><span class="secondary">{tr(`${s.design.finishes.length} of ${s.plan.rooms.length} rooms done`, `تم تحديد ${s.design.finishes.length} من ${s.plan.rooms.length} غرف`)}</span></div>
      ) : moving ? (
        <div class="hintbar busyhint"><Icon name="move" size={17} /><span class="grow">{tr(`Moving ${moving.code}: tap the new position`, `نقل ${moving.code}: اضغط على المكان الجديد`)}</span><button class="textbtn" onClick={() => setMoving(null)}>{tr('Cancel', 'إلغاء')}</button></div>
      ) : copying ? (
        <div class="hintbar busyhint"><Icon name="copy" size={17} /><span class="grow">{itemType(copying.typeId).mount === 'wall' ? tr(`Copy ${copying.code}: tap on any wall for each copy`, `نسخ ${copying.code}: اضغط على أي حائط لكل نسخة`) : tr(`Copy ${copying.code}: tap inside any room for each copy`, `نسخ ${copying.code}: اضغط داخل أي غرفة لكل نسخة`)}
          {plate > 1 && <small class="secondary"> · {tr(`The whole plate is copied (${plate} elements)`, `يتم نسخ الوش كاملًا (${plate} عناصر)`)}</small>}</span><button class="btn small primary" onClick={() => setCopying(null)}>{tr('Done', 'تم')}</button></div>
      ) : <>
        {mode === 'add' && !wide && addTools}
        {mode === 'route' && !wide && runTools}
        <div class="hintbar">{hint}</div>
      </>}
      <div class="work split">
        {wide && (
          <div class="sidepane">
            {!places ? <RoomList s={s} /> : <>
              {card}
              {!moving && !copying && (mode === 'add' ? addTools : mode === 'route' ? runTools : !card && (
                <div class="roomlist">{items.map((i) => (
                  <button class="row" key={i.id} onClick={() => setSelected(i.id)}><SymbolIcon type={i.typeId} size={28} color={itemColor(i)} /><span class="rowlabel">{itemType(i.typeId).title}<small>{[i.code, s.plan.rooms.find((r) => r.id === i.roomId)?.name].filter(Boolean).join(' · ')}</small></span></button>
                ))}</div>
              ))}
            </>}
          </div>
        )}
        <div class="main">
          <div class="stage">
            <PlanView session={s} rev={rev} resetKey={s.project.id}
              options={{ trades: true, focus: trade, layers, finishes: trade === 'finishes', selection: { item: selectedId ?? movingId ?? copyingId ?? start ?? undefined }, draft, draftColor: layer ? layerColor(layer) : undefined, grid }}
              events={{ onTap: tap }} />
            <div class="floating tr">
              <IconButton icon="zoomIn" label={tr('Zoom in', 'تكبير')} onClick={() => zoomPlan(1.35)} />
              <IconButton icon="zoomOut" label={tr('Zoom out', 'تصغير')} onClick={() => zoomPlan(1 / 1.35)} />
              <IconButton icon="fit" label={tr('Whole plan', 'كل المخطط')} onClick={() => zoomPlan(0)} />
            </div>
          </div>
          <div class="statusstrip">
            {places && <>
              <span title={tr('Existing', 'قائم')}><Icon name="ok" size={15} />{items.filter((i) => i.status === 'existing').length} {tr('existing', 'قائم')}</span>
              <span title={tr('Proposed', 'مقترح')}><Icon name="sparkles" size={15} />{items.filter((i) => i.status === 'proposed').length} {tr('proposed', 'مقترح')}</span>
            </>}
            {routable.length > 0 && <span><Icon name="ruler" size={15} />{meters(length, 1)} {unit.m}</span>}
            <span class="grow" />
            <span><Icon name="check" size={15} />{tr('Saved automatically', 'محفوظ تلقائيًا')}</span>
          </div>
          <div class="toolbar bottom tools">
            {places && modes.map((m) => (
              <button key={m} class={cls('toolbtn', mode === m && 'on')} style={mode === m ? { color: info.color } : undefined} onClick={() => setMode(m)}><Icon name={modeInfo[m][0]} size={21} /><span>{modeInfo[m][1]}</span></button>
            ))}
            <button class="toolbtn" onClick={() => openTakeoff(s, trade)}><Icon name="table" size={21} /><span>{tr('Quantities', 'الحصر')}</span></button>
            {places && <button class="toolbtn" onClick={() => void scanMessage()}><Icon name="camera" size={21} /><span>{tr('Camera', 'بالكاميرا')}</span></button>}
          </div>
        </div>
        {!wide && card}
      </div>
    </div>
  )
}

function nearestWall(walls: Wall[], p: Vec2, tolerance: number): Wall | undefined {
  let best = tolerance, found: Wall | undefined
  for (const w of walls) {
    const d = segmentDistance(p, w.start, w.end)
    if (d <= best) {
      best = d
      found = w
    }
  }
  return found
}

/** The element at a point: signs near it, or furniture it is inside */
export function hitItem(p: Vec2, tolerance: number, items: Item[]): Item | undefined {
  const far = (i: Item) => Math.hypot(i.position.x - p.x, i.position.y - p.y)
  const points = items.filter((i) => itemType(i.typeId).mount !== 'floor' && far(i) <= tolerance).sort((a, b) => far(a) - far(b))
  if (points.length) return points[0]
  return items.find((i) => {
    const t = itemType(i.typeId)
    if (t.mount !== 'floor') return false
    const a = (-i.rotation * Math.PI) / 180, d = sub(p, i.position), size = i.size ?? t.size ?? { x: 0.3, y: 0.3, z: 0.3 }
    const x = d.x * Math.cos(a) - d.y * Math.sin(a), y = d.x * Math.sin(a) + d.y * Math.cos(a)
    return Math.abs(x) <= size.x / 2 + tolerance / 2 && Math.abs(y) <= size.y / 2 + tolerance / 2
  })
}

/** The selected element, what can be done with it, and its runs */
export function ItemCard({ s, item, close, move, copy, wall }: { s: Session; item: Item; close: () => void; move: () => void; copy: () => void; wall: () => void }) {
  const type = itemType(item.typeId), color = itemColor(item)
  const size = item.size ?? type.size!
  const detail = [
    item.code, s.plan.rooms.find((r) => r.id === item.roomId)?.name,
    type.mount === 'floor' ? `${cm(size.x)}×${cm(size.y)} ${unit.cm}` : tr(`height ${cm(item.position.z)} cm`, `ارتفاع ${cm(item.position.z)} سم`),
    item.autoAdjusted ? tr('adjusted by rules', 'مضبوط بالقواعد') : '',
  ].filter(Boolean).join(' · ')
  const rotate = () => attempt(() => s.call('item.put', { item: { ...item, rotation: (item.rotation + 90) % 360 } }))
  const button = (title: string, icon: string, act: () => void, danger = false) => <button class={cls('btn', 'small', danger && 'danger')} onClick={act}><Icon name={icon} size={17} />{title}</button>
  return (
    <div class="dock">
      <div class="head">
        <SymbolIcon type={item.typeId} size={40} color={color} />
        <div class="t"><b>{type.title} <Badge color={color}>{catalog.statuses.find((x) => x.id === item.status)?.title}</Badge></b><small>{detail}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <div class="actions wrap">
        {button(tr('Edit', 'تعديل'), 'sliders', () => openItem(s, item, close))}
        <LinkButton s={s} item={item} />
        <LightButton s={s} item={item} />
        {button(tr('Move', 'نقل'), 'move', move)}
        {button(tr('Copy', 'نسخ'), 'copy', copy)}
        {type.mount === 'floor' && button(tr('Rotate', 'تدوير'), 'rotate', rotate)}
        {item.wallId && s.plan.walls.some((w) => w.id === item.wallId) && button(tr('Wall', 'الحائط'), 'panel', wall)}
        {button(tr('Delete', 'حذف'), 'trash', () => void deleteItem(s, item.id).then((ok) => { if (ok) close() }), true)}
      </div>
      <LinkLine s={s} item={item} />
      <ItemRuns session={s} item={item} />
      {item.notes && <p class="note">{item.notes}</p>}
    </div>
  )
}

function LayersSheet({ layers: first, onChange, close }: { layers: Set<string>; onChange: (l: Set<string>) => void; close: () => void }) {
  const [layers, setLayers] = useState(first)
  const set = (id: string, on: boolean) => {
    const next = new Set(layers)
    if (on) next.add(id)
    else next.delete(id)
    setLayers(next)
    onChange(next)
  }
  return (
    <Sheet title={tr('Layers', 'الطبقات')} close={close}>
      <Section>{catalog.layers.filter((l) => l.id !== 'none').map((l) => <Toggle key={l.id} label={<><span class="swatch" style={{ background: l.color }} /> {l.title}</>} value={layers.has(l.id)} onChange={(v) => set(l.id, v)} />)}</Section>
    </Sheet>
  )
}

/** Every room with its finishes, beside the plan */
function RoomList({ s }: { s: Session }) {
  return (
    <div class="roomlist">
      {s.plan.rooms.map((r) => {
        const f = s.design.finishes.find((x) => x.roomId === r.id)
        const names = catalog.surfaces.map((sf) => catalog.finishes.find((x) => x.id === f?.[sf.id as 'walls' | 'ceiling' | 'floor'])?.title).filter(Boolean)
        return <Row key={r.id} icon={f ? 'ok' : 'paint'} label={<>{r.name}<small>{names.join(' · ') || tr('Not set', 'غير محدد')}</small></>} chevron onClick={() => openFinishes(s, r)} />
      })}
    </div>
  )
}
