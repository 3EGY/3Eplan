// The survey's side panels: the project's layers, and a card for each kind of element
import type { ComponentChildren } from 'preact'
import { useRef, useState } from 'preact/hooks'
import { catalog } from './core'
import { layerTitle, openFinishes, openRun, runInfos } from './forms'
import { area, cm, L, meters, parseNumber, tr, unit } from './i18n'
import type { Fixture, Room, Route, SurveyLayer, SurveyMember } from './model'
import type { Session } from './state'
import { askText, attempt, cls, CmRow, confirmDelete, Icon, IconButton, Row } from './ui'

/** What is in hand, beside the walls */
export interface Picked { kind: 'item' | 'route' | 'stair' | 'room' | 'object'; id: string }

const button = (title: ComponentChildren, icon: string, act: () => void, danger = false) =>
  <button class={cls('btn', 'small', danger && 'danger')} onClick={act}><Icon name={icon} size={17} />{title}</button>

// MARK: - Layers

export function LayersPanel({ layers, hidden, onChange, open, close }: {
  layers: SurveyLayer[]; hidden: Set<string>; onChange: (hidden: Set<string>) => void; open: (m: SurveyMember) => void; close: () => void
}) {
  const [expanded, setExpanded] = useState<string | null>(null)
  const ids = layers.map((l) => l.id)
  const toggle = (id: string) => {
    const next = new Set(hidden)
    if (!next.delete(id)) next.add(id)
    onChange(next)
  }
  const alone = (id: string) => ids.every((x) => (x === id) !== hidden.has(x))
  const only = (id: string) => onChange(new Set(alone(id) ? [] : ids.filter((x) => x !== id)))
  const sections = [...new Set(layers.map((l) => l.section))]
  const count = ids.filter((x) => !hidden.has(x)).length
  return (
    <div class="dock layerdock">
      <div class="head">
        <span style={{ color: 'var(--tint)' }}><Icon name="layers" /></span>
        <div class="t"><b>{tr('Layers', 'الطبقات')}</b><small>{tr(`${count} of ${ids.length} shown`, `الظاهر ${count} من ${ids.length}`)}</small></div>
        <button class="textbtn" onClick={() => onChange(new Set())}>{tr('Show all', 'إظهار الكل')}</button>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      {!layers.length && <span class="note">{tr('The project is still empty.', 'المشروع ما زال فارغًا.')}</span>}
      {sections.map((section) => (
        <div key={section}>
          <div class="layersection">{section}</div>
          {layers.filter((l) => l.section === section).map((l) => {
            const on = !hidden.has(l.id), isOpen = expanded === l.id
            return (
              <div key={l.id}>
                <div class={cls('layerrow', !on && 'off')}>
                  <IconButton icon={on ? 'eye' : 'eyeOff'} label={on ? tr('Hide', 'إخفاء') : tr('Show', 'إظهار')} onClick={() => toggle(l.id)} size={19} />
                  <button class="name" aria-expanded={l.members.length ? isOpen : undefined} onClick={() => (l.members.length ? setExpanded(isOpen ? null : l.id) : toggle(l.id))}>
                    <span class="swatch" style={{ background: l.color }} /><span class="grow">{l.title}</span><small class="num">{l.count}</small>
                    {l.members.length > 0 && <Icon name={isOpen ? 'up' : 'down'} size={16} />}
                  </button>
                  <button class={cls('chip', 'small', alone(l.id) && 'on')} onClick={() => only(l.id)}>{tr('Only', 'فقط')}</button>
                </div>
                {isOpen && <div class="layermembers">{l.members.map((m) => (
                  <button class="row" key={`${m.kind}:${m.id}`} onClick={() => open(m)}><span class="rowlabel"><bdi>{m.title}</bdi><small><bdi>{m.detail}</bdi></small></span></button>
                ))}</div>}
              </div>
            )
          })}
        </div>
      ))}
    </div>
  )
}

// MARK: - A room

export function RoomCard({ s, room, alone, onAlone, close }: { s: Session; room: Room; alone: boolean; onAlone: () => void; close: () => void }) {
  const touched = useRef(false)
  const items = s.design.items.filter((i) => i.roomId === room.id)
  const finish = s.design.finishes.find((f) => f.roomId === room.id)
  const names = catalog.surfaces.map((sf) => catalog.finishes.find((x) => x.id === finish?.[sf.id as 'walls' | 'ceiling' | 'floor'])?.title).filter(Boolean)
  const rename = async () => {
    const name = await askText(L('Rename room'), room.name, L('Room name'))
    if (name) s.edit((d) => { const r = d.plan.rooms.find((x) => x.id === room.id); if (r) r.name = name })
  }
  /** One undo step for the whole series of changes */
  const setHeight = (height: number) => {
    if (attempt(() => { s.call('room.height', { id: room.id, height }, !touched.current); return true })) touched.current = true
  }
  const remove = async () => {
    const yes = await confirmDelete(tr(`Delete “${room.name}”?`, `حذف «${room.name}»؟`),
      tr('Its own walls, doors, windows and elements are deleted too. Walls shared with another room stay.', 'سيتم حذف حوائطها وأبوابها وشبابيكها وعناصرها. الحوائط المشتركة مع غرفة أخرى تبقى.'))
    if (yes && attempt(() => { s.call('room.delete', { id: room.id }); return true })) close()
  }
  return (
    <div class="dock">
      <div class="head">
        <span style={{ color: 'var(--tint)' }}><Icon name="panel" /></span>
        <div class="t"><b>{room.name}</b><small>{area(room.area)} {unit.m2} · {tr(`height ${cm(room.height)} cm`, `ارتفاع ${cm(room.height)} سم`)} · {tr(`elements: ${items.length}`, `العناصر: ${items.length}`)}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <div class="actions wrap">
        {button(L('Rename'), 'pencil', () => void rename())}
        {button(tr('Finishes', 'التشطيبات'), 'paint', () => openFinishes(s, room))}
        {button(alone ? tr('Show every room', 'عرض كل الغرف') : tr('This room only', 'هذه الغرفة فقط'), alone ? 'eye' : 'only', onAlone)}
        {button(tr('Delete', 'حذف'), 'trash', () => void remove(), true)}
      </div>
      <CmRow label={tr('Height (its walls follow)', 'الارتفاع (وحوائطها معها)')} value={room.height} min={1} max={10} onChange={setHeight} />
      {names.length > 0 && <p class="note">{names.join(' · ')}</p>}
    </div>
  )
}

// MARK: - A run, and an object the scanner saw

export function RouteCard({ s, route, close }: { s: Session; route: Route; close: () => void }) {
  const info = runInfos().find((r) => r.id === route.id)
  const code = (id: string) => s.design.items.find((i) => i.id === id)?.code ?? '—'
  const kind = catalog.kinds.find((k) => k.id === route.kind)?.title
  const remove = async () => {
    if (!(await confirmDelete(tr('Delete this route?', 'حذف هذا المسار؟')))) return
    if (attempt(() => { s.call('run.delete', { id: route.id }); return true })) close()
  }
  return (
    <div class="dock">
      <div class="head">
        <span style={{ color: 'var(--tint)' }}><Icon name="waypoints" /></span>
        <div class="t"><b>{route.code}</b><small>{[layerTitle(route.layer), kind].filter(Boolean).join(' · ')}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <div class="hrow values">
        <div><small>{tr('From – to', 'من – إلى')}</small><b dir="ltr">{code(route.startId)} – {code(route.endId)}</b></div>
        {info && <div><small>{tr('Length', 'الطول')}</small><b>{meters(info.length)} {unit.m}</b></div>}
        {info && <div><small>{tr('Bends', 'الانحناءات')}</small><b>{info.bends}</b></div>}
      </div>
      {info?.wires && <p class="note">{info.wires}</p>}
      <div class="actions wrap">
        {button(tr('Edit', 'تعديل'), 'sliders', () => openRun(s, route))}
        {button(tr('Delete', 'حذف'), 'trash', () => void remove(), true)}
      </div>
    </div>
  )
}

export function ObjectCard({ s, object, close }: { s: Session; object: Fixture; close: () => void }) {
  const edit = (change: (f: Fixture) => void) => s.edit((d) => { const f = d.plan.fixtures.find((x) => x.id === object.id); if (f) change(f) })
  const rename = async () => {
    const name = await askText(tr('Rename', 'إعادة تسمية'), object.name, tr('Name', 'الاسم'))
    if (name) edit((f) => { f.name = name })
  }
  const resize = async (key: 'x' | 'y' | 'z', title: string) => {
    const v = parseNumber((await askText(title, cm(object.size[key]), tr('cm', 'سم'))) ?? '')
    if (v && v > 0) edit((f) => { f.size[key] = v / 100 })
  }
  const remove = async () => {
    if (!(await confirmDelete(tr('Delete this element?', 'حذف هذا العنصر؟')))) return
    s.edit((d) => { d.plan.fixtures = d.plan.fixtures.filter((x) => x.id !== object.id) })
    close()
  }
  return (
    <div class="dock">
      <div class="head">
        <span style={{ color: 'var(--tint)' }}><Icon name="box" /></span>
        <div class="t"><b>{object.name}</b><small>{tr('Found by the scan', 'من المسح')}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <div class="actions wrap">
        {button(L('Rename'), 'pencil', () => void rename())}
        {button(tr('Rotate', 'تدوير'), 'rotate', () => edit((f) => { f.yaw += Math.PI / 2 }))}
        {button(tr('Delete', 'حذف'), 'trash', () => void remove(), true)}
      </div>
      <div>
        <Row label={tr('Width', 'العرض')} detail={`${cm(object.size.x)} ${unit.cm}`} chevron onClick={() => void resize('x', tr('Width (cm)', 'العرض (سم)'))} />
        <Row label={tr('Depth', 'العمق')} detail={`${cm(object.size.y)} ${unit.cm}`} chevron onClick={() => void resize('y', tr('Depth (cm)', 'العمق (سم)'))} />
        <Row label={tr('Height', 'الارتفاع')} detail={`${cm(object.size.z)} ${unit.cm}`} chevron onClick={() => void resize('z', tr('Height (cm)', 'الارتفاع (سم)'))} />
      </div>
    </div>
  )
}
