// Forms of the trades: an element, a run, a room's finishes, a lighting layout, the runs list and the element picker
import { useMemo, useState } from 'preact/hooks'
import { call, catalog, groupsOf, itemsIn, itemType, layerTrade, tradeInfo } from './core'
import { area, cm, meters, parseNumber, tr, unit } from './i18n'
import { kindIcon } from './icons'
import type { Finish, Item, Named, Room, Route, Status, Vec2, Wall } from './model'
import { isLamp, isLightSwitch } from './model'
import { alongFromLeft } from './plan2d'
import { ConductorDots, ConductorEditor, inkOf, isCable } from './settings'
import { SymbolIcon } from './shapes'
import type { Session } from './state'
import { settings } from './state'
import { TradeBar } from './takeoff'
import { ask, attempt, confirmDelete, Icon, openSheet, Row, Section, Segmented, Select, Sheet, StepRow, TextRow, toast, Toggle } from './ui'

const m = (v: number) => `${meters(v)} ${unit.m}`

export function StatusPicker({ value, onChange }: { value: Status; onChange: (s: Status) => void }) {
  return <Segmented value={value} onChange={onChange} options={catalog.statuses.map((s): [Status, string] => [s.id as Status, s.title])} />
}

/** An element is drawn green when found on site, otherwise in its network's colour */
export const itemColor = (i: Item) => (i.status === 'existing' ? '#338c4d' : inkOf({ ...itemType(i.typeId), layer: i.layer }))

// MARK: - Choosing an element

type Mount = 'wall' | 'ceiling' | 'floor'

export function ItemPalette({ trade, value, onChange, mounts }: { trade: string; value: string; onChange: (id: string) => void; mounts?: Mount[] }) {
  const fits = (i: Named) => !mounts || mounts.includes(i.mount as Mount)
  const groups = groupsOf(trade).filter((g) => itemsIn(g.id).some(fits))
  const [picked, setPicked] = useState('')
  const current = itemType(value)
  const group = groups.find((g) => g.id === picked)?.id ?? groups.find((g) => g.id === current.group)?.id ?? groups[0]?.id ?? ''
  const color = tradeInfo(trade).color
  return (
    <div class="palette" style={{ '--c': color }}>
      <div class="tabs">{groups.map((g) => <button key={g.id} class={g.id === group ? 'on' : ''} onClick={() => setPicked(g.id)}>{g.title}</button>)}</div>
      <div class="items">
        {itemsIn(group).filter(fits).map((i) => (
          <button key={i.id} class={i.id === value ? 'ptile on' : 'ptile'} onClick={() => onChange(i.id)}>
            <SymbolIcon type={i.id} size={30} /><span>{i.title}</span>
          </button>
        ))}
      </div>
    </div>
  )
}

export const openItemPicker = (o: { trade: string; status: Status; onStatus: (s: Status) => void; onPick: (trade: string, id: string) => void }) =>
  openSheet((close) => <PickerSheet {...o} close={close} />)

function PickerSheet({ trade: first, status: st, onStatus, onPick, close }: { trade: string; status: Status; onStatus: (s: Status) => void; onPick: (trade: string, id: string) => void; close: () => void }) {
  const [trade, setTrade] = useState(first)
  const [status, setStatus] = useState(st)
  return (
    <Sheet title={tr('Choose an element', 'اختر العنصر')} close={close} wide tall>
      <div style={{ marginBottom: '12px' }}><TradeBar value={trade} onChange={(t) => { if (tradeInfo(t).placesItems !== false) setTrade(t) }} counts={{}} /></div>
      <div style={{ maxWidth: '320px', marginBottom: '16px' }}><StatusPicker value={status} onChange={(s) => { setStatus(s); onStatus(s) }} /></div>
      {groupsOf(trade).map((g) => (
        <section class="group" key={g.id}>
          <h2>{g.title}</h2>
          <div class="pgrid" style={{ '--c': tradeInfo(trade).color }}>
            {itemsIn(g.id).map((i) => (
              <button class="ptile" key={i.id} onClick={() => { onPick(trade, i.id); close() }}><SymbolIcon type={i.id} size={40} /><span>{i.title}</span></button>
            ))}
          </div>
        </section>
      ))}
    </Sheet>
  )
}

// MARK: - Placing with the rules

interface Placed { question?: { kind: string; distance: number; switchTitle?: string }; item?: Item; notes?: string[] }

async function askRule(q: NonNullable<Placed['question']>): Promise<string | null> {
  const e = settings.value.electrical
  const cancel = { label: tr('Cancel', 'إلغاء الإضافة'), cancel: true }
  if (q.kind === 'nearDoor') {
    const i = await ask(tr('The switch is near a door', 'المفتاح قريب من باب'),
      tr(`It is ${cm(q.distance)} cm from the door edge.`, `المسافة الحالية من حافة الباب ${cm(q.distance)} سم.`), [
        { label: tr(`Set ${cm(e.doorOffset)} cm from the door (handle side)`, `اضبطه على بُعد ${cm(e.doorOffset)} سم من الباب (جهة المقبض)`) },
        { label: tr('Keep where I tapped', 'اتركه حيث ضغطت') }, cancel])
    return i < 0 ? null : i === 0 ? 'snap' : 'keep'
  }
  const shift = cm(e.socketShift), name = q.switchTitle ?? tr('switch', 'المفتاح')
  const i = await ask(tr('The socket is at a switch', 'البريزة في مكان مفتاح'),
    tr(`It is ${cm(q.distance)} cm from the ${name}. Where should it go?`, `تبعد ${cm(q.distance)} سم عن ${name}. أين تريد وضعها؟`), [
      { label: tr(`Shift right ${shift} cm`, `إزاحة يمين ${shift} سم`) },
      { label: tr(`Shift left ${shift} cm`, `إزاحة يسار ${shift} سم`) },
      { label: tr(`Below the switch at ${cm(e.socketBelowHeight)} cm`, `أسفل المفتاح على ارتفاع ${cm(e.socketBelowHeight)} سم`) },
      { label: tr('Keep where I tapped', 'اتركها حيث ضغطت') }, cancel])
  return i < 0 ? null : ['shiftRight', 'shiftLeft', 'below', 'keep'][i]
}

/** Places an element, asking what the rules ask; null when nothing was placed */
export async function placeItem(s: Session, name: 'place.wall' | 'place.free', payload: unknown): Promise<Item | null> {
  let out = attempt(() => s.call<Placed>(name, payload))
  while (out?.question) {
    const choice = await askRule(out.question)
    if (!choice) return null
    out = attempt(() => s.call<Placed>('place.answer', { choice }))
  }
  const item = out?.item
  if (!item) return null
  const title = itemType(item.typeId).title
  toast(item.status === 'existing'
    ? tr(`${title} recorded as found (${item.code})`, `تم تسجيل ${title} كما هو (${item.code})`)
    : [tr(`${title} added (${item.code})`, `تمت إضافة ${title} (${item.code})`), ...(out?.notes ?? [])].join(' · '))
  return item
}

// MARK: - One element

export const openItem = (s: Session, item: Item, onDelete?: () => void) => openSheet((close) => <ItemForm session={s} initial={item} close={close} onDelete={onDelete} />)

export async function deleteItem(s: Session, id: string): Promise<boolean> {
  if (!(await confirmDelete(tr('Delete this element?', 'حذف هذا العنصر؟'), tr('Routes connected to it are removed too.', 'سيتم حذف المسارات المتصلة به أيضًا.')))) return false
  const code = s.design.items.find((i) => i.id === id)?.code ?? ''
  if (attempt(() => { s.call('item.delete', { id }); return true })) toast(tr(`${code} deleted`, `تم حذف ${code}`))
  return true
}

function CmInput({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  return <label class="row"><span class="rowlabel">{label}</span><input class="field num" inputMode="decimal" dir="ltr" value={value} onFocus={(e) => e.currentTarget.select()} onInput={(e) => onChange(e.currentTarget.value)} /></label>
}

const typedCm = (t: string) => {
  const v = parseNumber(t)
  return v === null || v < 0 ? null : v / 100
}

function ItemForm({ session: s, initial, close, onDelete }: { session: Session; initial: Item; close: () => void; onDelete?: () => void }) {
  const [item, setItem] = useState(initial)
  const type = itemType(item.typeId), mount = type.mount ?? 'wall'
  const wall: Wall | undefined = s.plan.walls.find((w) => w.id === item.wallId)
  const room = s.plan.rooms.find((r) => r.id === item.roomId)
  const info = useMemo(() => (wall ? attempt(() => call<{ rightSign: number }>('wall.info', { id: wall.id })) : null), [wall])
  const sign = info?.rightSign ?? 1
  const wallLength = wall ? Math.hypot(wall.end.x - wall.start.x, wall.end.y - wall.start.y) : 0
  const size = item.size ?? settings.value.look.sizes[item.typeId] ?? type.size!
  const [height, setHeight] = useState(cm(initial.position.z))
  const [left, setLeft] = useState(() => (wall ? cm(sign > 0 ? offsetOf(wall, initial.position) : wallLength - offsetOf(wall, initial.position)) : '0'))
  const [dims, setDims] = useState<[string, string, string]>([cm(size.x), cm(size.y), cm(size.z)])
  const connected = s.design.routes.some((r) => r.startId === item.id || r.endId === item.id)
  const ceiling = wall?.height ?? room?.height ?? Math.max(0, ...s.plan.rooms.map((r) => r.height), ...s.plan.walls.map((w) => w.height))
  const networks = tradeInfo(type.trade ?? 'electrical').layers ?? []

  const proposed = (() => {
    const p = structuredClone(item)
    if (mount !== 'floor') {
      const h = typedCm(height)
      if (h === null || h > ceiling + 0.001) return null
      p.position.z = h
    }
    if (mount === 'wall' && wall) {
      const d = typedCm(left)
      if (d === null || d > wallLength + 0.001) return null
      const x = sign > 0 ? d : wallLength - d, l = wallLength || 1
      p.position.x = wall.start.x + ((wall.end.x - wall.start.x) / l) * x
      p.position.y = wall.start.y + ((wall.end.y - wall.start.y) / l) * x
    }
    if (mount === 'floor') {
      const [a, b, c] = dims.map(typedCm)
      if (!a || !b || !c || a >= 20 || b >= 20 || c >= 10) return null
      const t = type.size!
      if (Math.abs(a - t.x) < 0.0005 && Math.abs(b - t.y) < 0.0005 && Math.abs(c - t.z) < 0.0005) delete p.size
      else p.size = { x: a, y: b, z: c }
    }
    return p
  })()
  const overlaps = !!proposed && mount === 'wall' && !!wall && !!attempt(() => call<{ overlaps: boolean }>('item.check', { item: proposed }))?.overlaps
  const setType = (id: string) => {
    const t = itemType(id)
    const next = { ...item, typeId: id, layer: t.layer ?? 'none' }
    if (mount === 'floor') {
      delete next.size
      setDims([cm(t.size!.x), cm(t.size!.y), cm(t.size!.z)])
    }
    setItem(next)
  }
  const save = () => {
    if (proposed && attempt(() => { s.call('item.put', { item: proposed }); return true })) close()
  }
  const standard = () => {
    const h = attempt(() => call<{ height: number }>('settings.height', { typeId: item.typeId, wallHeight: wall?.height ?? ceiling }))
    if (h) setHeight(cm(h.height))
  }
  return (
    <Sheet title={item.code} close={close} left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>}
      right={<button class="textbtn bold" disabled={!proposed} onClick={save}>{tr('Save', 'حفظ')}</button>}>
      <Section>
        <div class="row"><SymbolIcon type={item.typeId} size={40} color={itemColor(item)} /><span class="rowlabel"><b>{type.title}</b><small>{tradeInfo(type.trade ?? '').title}</small></span></div>
        <Select label={tr('Type', 'النوع')} value={item.typeId} disabled={connected} options={catalog.items.filter((i) => i.trade === type.trade && i.mount === mount).map((i) => [i.id, i.title])} onChange={setType} />
        <div class="pad"><StatusPicker value={item.status} onChange={(status) => setItem({ ...item, status })} /></div>
        <TextRow ltr label={tr('Code', 'الكود')} value={item.code} onChange={(code) => setItem({ ...item, code })} />
        {room && <Row label={tr('Room', 'الغرفة')} detail={room.name} />}
        {(isLamp(item.typeId) || isLightSwitch(item.typeId)) && s.design.items.some((i) => i.id === item.id) && <Row icon={isLamp(item.typeId) ? 'toggle' : 'light'} label={isLamp(item.typeId) ? tr('The switch that works it', 'المفتاح الذي يشغّلها') : tr('The lamps it works', 'اللمبات التي يشغّلها')} chevron onClick={() => { close(); void import('./links').then((m) => m.openLinks(s, item.id)) }} />}
        {isLamp(item.typeId) && s.design.items.some((i) => i.id === item.id) && <Row icon="light" label={tr('Light settings', 'إعدادات الإضاءة')} chevron onClick={() => { close(); void import('./lamps').then((m) => m.openLamp(s, item.id)) }} />}
      </Section>
      <Section title={tr('Position', 'الموقع')}>
        {mount !== 'floor' && <CmInput label={tr('Height from floor (cm)', 'الارتفاع من الأرض (سم)')} value={height} onChange={setHeight} />}
        {mount === 'wall' && (wall ? <>
          <CmInput label={tr('From the left corner (cm)', 'من الركن الأيسر (سم)')} value={left} onChange={setLeft} />
          <Row label={tr('Wall length', 'طول الحائط')} detail={`${cm(wallLength)} ${unit.cm}`} />
          <Row icon="undo" label={tr('Use the standard height', 'استخدم الارتفاع القياسي')} onClick={standard} />
        </> : <div class="pad" style={{ color: 'var(--orange)' }}>{tr('The wall of this element was removed', 'الحائط الخاص بهذا العنصر لم يعد موجودًا')}</div>)}
        {mount === 'floor' && <>
          <StepRow label={tr('Rotation', 'الدوران')} value={item.rotation} text={`${Math.round(item.rotation)}°`} min={-180} max={360} step={15} onChange={(rotation) => setItem({ ...item, rotation })} />
          {[tr('Width (cm)', 'العرض (سم)'), tr('Depth (cm)', 'العمق (سم)'), tr('Height (cm)', 'الارتفاع (سم)')].map((label, i) => (
            <CmInput key={label} label={label} value={dims[i]} onChange={(v) => setDims(dims.map((x, n) => (n === i ? v : x)) as [string, string, string])} />
          ))}
        </>}
        {!proposed && <div class="pad note" style={{ color: 'var(--red)' }}>{tr('Enter values within the room dimensions', 'أدخل قيمًا داخل أبعاد الغرفة')}</div>}
        {overlaps && <div class="pad note" style={{ color: 'var(--orange)' }}>{tr('Overlaps a door or window', 'يتداخل مع باب أو شباك')}</div>}
      </Section>
      {networks.length > 0 && (
        <Section title={tr('Network', 'الشبكة')} footer={connected ? tr('Connected to routes; delete the routes to change the network', 'متصل بمسارات؛ احذف المسارات لتغيير الشبكة') : undefined}>
          <Select label={tr('Network', 'الشبكة')} value={item.layer} disabled={connected} options={networks.map((l) => [l, layerTitle(l)])} onChange={(layer) => setItem({ ...item, layer })} />
        </Section>
      )}
      <Section title={tr('Notes', 'ملاحظات')}><textarea class="field" dir="auto" value={item.notes} placeholder={tr('Notes', 'ملاحظات')} onInput={(e) => setItem({ ...item, notes: e.currentTarget.value })} /></Section>
      <Section><Row danger icon="trash" label={tr('Delete element', 'حذف العنصر')} onClick={() => void deleteItem(s, item.id).then((ok) => { if (ok) { close(); onDelete?.() } })} /></Section>
    </Sheet>
  )
}

const offsetOf = (w: Wall, p: Vec2) => alongFromLeft(w, p, 1)
export const layerTitle = (id: string) => catalog.layers.find((l) => l.id === id)?.title ?? id

// MARK: - One run

interface RunInfo { id: string; length: number; total: number; bends: number; warning: boolean; wires: string; wireLength: number }
export const runInfos = (): RunInfo[] => attempt(() => call<RunInfo[]>('runs.info')) ?? []

export const openRun = (s: Session, route: Route, saved?: () => void) => openSheet((close) => <RouteForm session={s} initial={route} close={close} saved={saved} />)

function RouteForm({ session: s, initial, close, saved }: { session: Session; initial: Route; close: () => void; saved?: () => void }) {
  const [route, setRoute] = useState(initial)
  const [height, setHeight] = useState(cm(initial.elevation))
  const [ceilingHeight, setCeiling] = useState(cm(initial.underFloor || initial.elevation < 0.5 ? 2.6 : initial.elevation))
  const [diameter, setDiameter] = useState(String(initial.diameterMM))
  const [count, setCount] = useState(String(initial.quantity))
  const pipe = layerTrade(route.layer) === 'plumbing'
  const known = s.design.routes.some((r) => r.id === initial.id)
  const name = (id: string) => {
    const i = s.design.items.find((x) => x.id === id)
    return i ? `${i.code} · ${itemType(i.typeId).title}` : '—'
  }
  const proposed = (() => {
    const h = typedCm(height), d = parseNumber(diameter), n = parseNumber(count)
    if (h === null || h > 20 || d === null || d < 1 || d > 1000 || n === null || n < 1 || n > 100) return null
    const r: Route = { ...route, elevation: h, diameterMM: Math.round(d), quantity: Math.round(n) }
    const o = initial
    const changed = r.kind !== o.kind || r.underFloor !== o.underFloor || JSON.stringify(r.conductors) !== JSON.stringify(o.conductors) || r.diameterMM !== o.diameterMM
      || r.quantity !== o.quantity || r.notes !== o.notes || Math.abs(r.elevation - o.elevation) > 0.005
    // A run laid automatically becomes the user's once changed: laying the runs again keeps it
    if (r.isAuto && changed) r.isAuto = false
    return r
  })()
  const info = proposed ? attempt(() => call<RunInfo>('run.info', { route: proposed })) : null
  const ok = !!proposed && !!info && info.length > 0.001
  const save = () => {
    if (proposed && attempt(() => { s.call('run.put', { route: proposed }); return true })) {
      close()
      saved?.()
    }
  }
  const remove = async () => {
    if (!(await confirmDelete(tr('Delete this route?', 'حذف هذا المسار؟')))) return
    if (attempt(() => { s.call('run.delete', { id: route.id }); return true })) close()
  }
  return (
    <Sheet title={route.code} close={close} left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>}
      right={<button class="textbtn bold" disabled={!ok} onClick={save}>{tr('Save', 'حفظ')}</button>}>
      <Section title={pipe ? tr('Pipe', 'ماسورة') : tr('Conduit', 'خرطوم / مواسير')}>
        <Row label={tr('Network', 'الشبكة')} detail={layerTitle(route.layer)} />
        <Row label={tr('From', 'من')} detail={name(route.startId)} />
        <Row label={tr('To', 'إلى')} detail={name(route.endId)} />
      </Section>
      <Section title={tr('Run', 'التمديد')} footer={route.isAuto
        ? tr('Laid automatically. If you change it, it is kept when the runs are laid again.', 'مرسوم تلقائيًا. إذا عدّلته يبقى كما هو عند إعادة رسم التمديدات.')
        : tr('Not ticked: the run goes up into the ceiling. Ticked: it goes down under the floor.', 'بدون علامة: التمديد يطلع إلى السقف. مع العلامة: ينزل تحت الأرض.')}>
        <Select label={tr('Purpose', 'الغرض')} value={route.kind} options={catalog.kinds.filter((k) => !k.trade || k.trade === layerTrade(route.layer)).map((k) => [k.id, k.title])} onChange={(kind) => setRoute({ ...route, kind })} />
        <Toggle label={tr('Under the floor', 'تمديد أرضي')} value={route.underFloor} onChange={(underFloor) => {
          if (underFloor) { setCeiling(height); setHeight('0') } else setHeight(ceilingHeight)
          setRoute({ ...route, underFloor })
        }} />
      </Section>
      {!pipe && (
        <Section title={tr('Wires and cables', 'الأسلاك والكابلات')} footer={tr('Each wire is counted in the takeoff by size and colour, with the slack left in the boxes.', 'كل سلك يُحسب في الحصر حسب مقاسه ولونه مع الطول المتروك في العلب.')}>
          <ConductorEditor list={route.conductors} onChange={(conductors) => setRoute({ ...route, conductors })} />
        </Section>
      )}
      <Section title={tr('Properties', 'الخصائص')} footer={tr('Length includes the rise and drop at both ends', 'الطول يشمل الصعود والنزول عند الطرفين')}>
        <CmInput label={pipe ? tr('Pipe level (cm)', 'منسوب الماسورة (سم)') : tr('Route level (cm)', 'منسوب المسار (سم)')} value={height} onChange={setHeight} />
        <CmInput label={tr('Diameter (mm)', 'القطر (مم)')} value={diameter} onChange={setDiameter} />
        <CmInput label={tr('Parallel runs', 'عدد المواسير المتوازية')} value={count} onChange={setCount} />
        {ok && info ? <>
          <Row label={tr('Run length', 'طول المسار')} detail={m(info.length)} />
          <Row label={tr('Total', 'الإجمالي')} detail={m(info.total)} />
          <Row label={tr('Bends', 'عدد الانحناءات')} detail={info.bends} />
          {info.warning && <div class="pad note" style={{ color: 'var(--orange)' }}>{tr('Longer than your review limits; consider a pull box', 'أطول من حدود المراجعة؛ فكّر في علبة سحب')}</div>}
        </> : <div class="pad note" style={{ color: 'var(--red)' }}>{tr('Check the values', 'راجع القيم')}</div>}
      </Section>
      <Section title={tr('Notes', 'ملاحظات')}><textarea class="field" dir="auto" value={route.notes} placeholder={tr('Notes', 'ملاحظات')} onInput={(e) => setRoute({ ...route, notes: e.currentTarget.value })} /></Section>
      {known && <Section><Row danger icon="trash" label={tr('Delete route', 'حذف المسار')} onClick={() => void remove()} /></Section>}
    </Sheet>
  )
}

// MARK: - The runs of a trade

export function outcomeText(o: { made: number; kept: number; boxes: number }): string {
  if (o.made === 0) return tr('Nothing to join: add switches, lights, sockets, a panel or an IT box (or water points, a valve and a chamber).', 'لا يوجد ما يتم توصيله: أضف مفاتيح وإضاءة وبرايز وطبلون أو صندوق شبكة (أو نقاط مياه ومحبس وغرفة تفتيش).')
  let t = tr(`${o.made} runs laid`, `تم رسم ${o.made} تمديد`)
  if (o.kept > 0) t += tr(`, ${o.kept} of yours kept`, `، مع الإبقاء على ${o.kept} من تمديداتك`)
  if (o.boxes > 0) t += tr(`, ${o.boxes} room boxes added`, `، وإضافة ${o.boxes} بواط للغرف`)
  return t
}

export function layRuns(s: Session, trade: string) {
  const out = attempt(() => s.call<{ made: number; kept: number; boxes: number }>('runs.auto', { trade }))
  if (out) toast(outcomeText(out), out.made === 0)
}

export const openRuns = (s: Session, trade: string, drawManual: () => void) => openSheet((close) => <RunsSheet session={s} trade={trade} drawManual={drawManual} close={close} />)

function RunsSheet({ session: s, trade, drawManual, close }: { session: Session; trade: string; drawManual: () => void; close: () => void }) {
  s.rev.value
  const routes = s.design.routes.filter((r) => layerTrade(r.layer) === trade).sort((a, b) => a.code.localeCompare(b.code))
  const infos = new Map(runInfos().map((i) => [i.id, i]))
  const manual = routes.filter((r) => !r.isAuto), auto = routes.filter((r) => r.isAuto)
  const conduit = routes.reduce((t, r) => t + (infos.get(r.id)?.total ?? 0), 0)
  const wire = routes.reduce((t, r) => t + (infos.get(r.id)?.wireLength ?? 0) * r.quantity * r.conductors.filter((c) => !isCable(c)).length, 0)
  const item = (id: string) => s.design.items.find((i) => i.id === id)
  const row = (r: Route) => {
    const a = item(r.startId), b = item(r.endId), i = infos.get(r.id)
    return (
      <button class="row" key={r.id} onClick={() => openRun(s, r)}>
        <span class="rowlabel">
          <b dir="ltr">{r.code} · {a?.code ?? '?'} → {b?.code ?? '?'}</b>
          <small>{a ? itemType(a.typeId).title : ''} {tr('→', '←')} {b ? itemType(b.typeId).title : ''}</small>
          <small>Ø{r.diameterMM} · {m(i?.length ?? 0)} · {r.underFloor ? tr('under the floor', 'أرضي') : tr('ceiling', 'سقف')}{i?.wires ? ' · ' : ''}{i?.wires && <span dir="auto">{i.wires}</span>}</small>
        </span>
        {i?.warning && <span style={{ color: 'var(--orange)' }}><Icon name="warning" size={17} /></span>}
        <ConductorDots list={r.conductors} />
      </button>
    )
  }
  const clear = async () => {
    if (await confirmDelete(tr('Remove all auto runs of this trade?', 'حذف كل التمديدات التلقائية لهذا التخصص؟'), '', tr('Remove', 'حذف'))) attempt(() => s.call('runs.clear', { trade }))
  }
  return (
    <Sheet title={`${tr('Runs', 'التمديدات')} – ${tradeInfo(trade).title}`} close={close} wide tall left={<span />} right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      <Section footer={tr('Your manual runs, and auto runs you changed, are kept when the runs are laid again.', 'تمديداتك اليدوية والتمديدات التلقائية التي عدّلتها تبقى كما هي عند إعادة الرسم.')}>
        <div class="pad">
          <b>{tr(`${routes.length} runs · ${manual.length} manual`, `${routes.length} تمديد · ${manual.length} يدوي`)}</b>
          <div class="note">{trade === 'plumbing' ? tr('Pipes', 'المواسير') : tr('Conduits', 'الخراطيم')}: {m(conduit)}</div>
          {trade === 'electrical' && <div class="note">{tr('Wires', 'الأسلاك')}: {m(wire)}</div>}
        </div>
        <Row icon="wand" label={tr('Lay the runs automatically', 'رسم التمديدات تلقائيًا')} onClick={() => layRuns(s, trade)} />
        {auto.length > 0 && <Row danger icon="trash" label={tr('Remove the auto runs', 'حذف التمديدات التلقائية')} onClick={() => void clear()} />}
      </Section>
      <Section title={tr('Manual and extra runs', 'التمديدات اليدوية والإضافية')} footer={tr('For runs inside a room between sockets, or any extra run: tap the start element, the bends, then the end element.', 'للتمديدات داخل الغرفة بين البرايز وبعضها أو أي تمديد إضافي: اضغط على عنصر البداية ثم نقاط الانحناء ثم عنصر النهاية.')}>
        {manual.map(row)}
        <Row icon="hand" label={tr('Draw a manual run', 'رسم تمديد يدوي')} onClick={() => { close(); drawManual() }} />
      </Section>
      {catalog.kinds.filter((k) => auto.some((r) => r.kind === k.id)).map((k) => (
        <Section key={k.id} title={<><Icon name={kindIcon[k.id] ?? 'route'} size={15} />{k.title}</>}>{auto.filter((r) => r.kind === k.id).map(row)}</Section>
      ))}
    </Sheet>
  )
}

/** The runs joined to an element, with their wires */
export function ItemRuns({ session: s, item }: { session: Session; item: Item }) {
  const runs = s.design.routes.filter((r) => r.startId === item.id || r.endId === item.id)
  if (!runs.length) return null
  return (
    <div class="chips">
      {runs.map((r) => {
        const other = s.design.items.find((i) => i.id === (r.startId === item.id ? r.endId : r.startId))
        const wires = r.conductors.filter((c) => !isCable(c)).length, cables = r.conductors.filter(isCable)
        return (
          <button class="chip small" key={r.id} onClick={() => openRun(s, r)}>
            <Icon name={tr('right', 'left')} size={14} />{other ? `${other.code} ${itemType(other.typeId).title}` : r.code}
            <span class="secondary">{wires ? tr(`${wires} wires`, `${wires} سلك`) : cables.length ? cables.map((c) => c.cable).join(' + ') : `Ø${r.diameterMM}`}</span>
            <ConductorDots list={r.conductors} />
          </button>
        )
      })}
    </div>
  )
}

// MARK: - Finishes of a room

interface Surfaces { id: string; floorArea: number; perimeter: number; openingArea: number; wallNet: number }

export const openFinishes = (s: Session, room: Room) => openSheet((close) => <FinishForm session={s} room={room} close={close} />)

function FinishForm({ session: s, room, close }: { session: Session; room: Room; close: () => void }) {
  const saved = s.design.finishes.find((f) => f.roomId === room.id)
  const [finish, setFinish] = useState<Finish>(saved ?? { roomId: room.id })
  const [tile, setTile] = useState(saved?.wallTileHeight ? cm(saved.wallTileHeight) : '')
  const measured = useMemo(() => attempt(() => call<Surfaces[]>('surfaces'))?.find((x) => x.id === room.id), [])
  const put = (all: boolean) => {
    const f: Finish = { ...finish }
    const h = f.walls === 'fin.walltile' ? typedCm(tile) : null
    if (h) f.wallTileHeight = h
    else delete f.wallTileHeight
    if (attempt(() => { s.call('finish.put', { finish: f, all }); return true })) {
      close()
      toast(all ? tr('Applied to all rooms', 'تم التطبيق على كل الغرف') : tr(`Finishes saved for ${room.name}`, `تم حفظ تشطيبات ${room.name}`))
    }
  }
  return (
    <Sheet title={room.name} close={close} tall left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>} right={<button class="textbtn bold" onClick={() => put(false)}>{tr('Save', 'حفظ')}</button>}>
      {measured && (
        <Section title={tr('Measured', 'المقاسات')}>
          <Row label={tr('Floor', 'الأرضية')} detail={`${area(measured.floorArea)} ${unit.m2}`} />
          <Row label={tr('Walls (net)', 'الحوائط (صافي)')} detail={`${area(measured.wallNet)} ${unit.m2}`} />
          <Row label={tr('Openings deducted', 'الفتحات المخصومة')} detail={`${area(measured.openingArea)} ${unit.m2}`} />
          <Row label={tr('Perimeter', 'المحيط')} detail={m(measured.perimeter)} />
        </Section>
      )}
      {catalog.surfaces.map((sf) => {
        const key = sf.id as 'walls' | 'ceiling' | 'floor'
        const pick = (id?: string) => {
          const next = { ...finish }
          if (id) next[key] = id
          else delete next[key]
          setFinish(next)
        }
        return (
          <Section key={sf.id} title={sf.title}>
            <Row label={tr('Not set', 'غير محدد')} selected={!finish[key]} onClick={() => pick()} />
            {catalog.finishes.filter((f) => f.surface === key).map((f) => <Row key={f.id} label={f.title} selected={finish[key] === f.id} onClick={() => pick(f.id)} />)}
            {key === 'walls' && finish.walls === 'fin.walltile' && <CmInput label={tr('Tile height (cm, empty = full)', 'ارتفاع السيراميك (سم، فارغ = كامل)')} value={tile} onChange={setTile} />}
          </Section>
        )
      })}
      <Section><Row icon="copy" label={tr('Apply to all rooms', 'تطبيق على كل الغرف')} onClick={() => put(true)} /></Section>
    </Sheet>
  )
}

// MARK: - Lights in rows and columns

export const openLights = (s: Session) => openSheet((close) => <LightSheet session={s} close={close} />)

function LightSheet({ session: s, close }: { session: Session; close: () => void }) {
  const rooms = s.plan.rooms
  const [roomId, setRoom] = useState(() => [...rooms].sort((a, b) => b.area - a.area)[0]?.id ?? '')
  const [typeId, setType] = useState('el.lspot')
  const [rows, setRows] = useState(2)
  const [columns, setColumns] = useState(2)
  const room = rooms.find((r) => r.id === roomId)
  const points = room ? attempt(() => call<Vec2[]>('lights.preview', { roomId, typeId, rows, columns })) ?? [] : []
  const types = catalog.items.filter((i) => i.trade === 'electrical' && i.mount === 'ceiling' && i.layer === 'lighting')
  const add = () => {
    const out = attempt(() => s.call<{ count: string; room: string }>('lights.add', { roomId, typeId, rows, columns }))
    if (!out) return
    close()
    toast(tr(`${out.count} lights added to ${out.room}`, `تمت إضافة ${out.count} نقطة إنارة في ${out.room}`))
  }
  const poly = room?.floorPolygon ?? []
  const xs = poly.map((p) => p.x), ys = poly.map((p) => p.y)
  const x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys), pad = Math.max(x1 - x0, y1 - y0) * 0.04
  return (
    <Sheet title={tr('Lighting layout', 'توزيع الإنارة')} close={close} left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>}
      right={<button class="textbtn bold" disabled={!points.length} onClick={add}>{tr('Add', 'إضافة')}</button>}>
      <Section>
        <Select label={tr('Room', 'الغرفة')} value={roomId} options={rooms.map((r) => [r.id, `${r.name} · ${area(r.area)} ${unit.m2}`])} onChange={setRoom} />
        <Select label={tr('Light type', 'نوع الإنارة')} value={typeId} options={types.map((t) => [t.id, t.title])} onChange={setType} />
        <StepRow label={tr('Rows', 'الصفوف')} value={rows} min={1} max={12} onChange={setRows} />
        <StepRow label={tr('Columns', 'الأعمدة')} value={columns} min={1} max={12} onChange={setColumns} />
      </Section>
      {poly.length > 2 && (
        <Section footer={tr(`${points.length} points, evenly spaced`, `${points.length} نقطة موزعة بالتساوي`)}>
          <div class="pad">
            <svg width="100%" height="220" viewBox={`${x0 - pad} ${-y1 - pad} ${x1 - x0 + 2 * pad} ${y1 - y0 + 2 * pad}`}>
              <polygon points={poly.map((p) => `${p.x},${-p.y}`).join(' ')} fill="var(--fill)" stroke="currentColor" stroke-width={pad / 3} />
              {points.map((p) => <circle cx={p.x} cy={-p.y} r={pad * 0.75} fill={catalog.layers.find((l) => l.id === 'lighting')?.color ?? '#d08a00'} />)}
            </svg>
          </div>
        </Section>
      )}
    </Sheet>
  )
}
