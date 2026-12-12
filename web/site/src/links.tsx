// Which lamps each button of a switch works, and which switch works a lamp: chosen from either side
import { useState } from 'preact/hooks'
import { call, itemType } from './core'
import { itemColor, layRuns } from './forms'
import { tr } from './i18n'
import type { Item, LightSpec } from './model'
import { isLamp, isLightSwitch } from './model'
import { SymbolIcon } from './shapes'
import type { Session } from './state'
import { attempt, cls, forwardIcon, Icon, openSheet, Row, Section, Segmented, Sheet } from './ui'

export interface LampNow {
  id: string; level: number; problem?: string; title?: string; fix?: string; switches: string[]; gang: number; spec: LightSpec; swatch: string
  /** Where it is worked from, in words */
  from: string
}
export interface SwitchNow {
  id: string; gangs: string[][]; problem?: string; title?: string; fix?: string; partners: string[]
  /** Lamps given to each button that its runs do not reach yet */
  waiting: string[][]
}
export interface Circuits { lamps: LampNow[]; switches: SwitchNow[] }

/** Where lamps go: a switch, none of them, or the one their wires come from */
interface Change { lamps: string[]; to: string; gang?: number }

const circuitsOf = (): Circuits => attempt(() => call<Circuits>('lighting.circuits', {})) ?? { lamps: [], switches: [] }
export const buttonName = (g: number) => tr(`Button ${g + 1}`, `الزر ${g + 1}`)
/** The lamps of a button, their runs laid or not */
export const lampsOn = (w: SwitchNow, g: number): string[] => [...w.gangs[g], ...(w.waiting?.[g] ?? [])]

const find = (s: Session, id: string) => s.design.items.find((i) => i.id === id)
const roomName = (s: Session, i: Item) => s.plan.rooms.find((r) => r.id === i.roomId)?.name
const codes = (s: Session, ids: string[]) => ids.map((id) => find(s, id)?.code).filter(Boolean).join(tr(', ', '، '))
const give = (s: Session, changes: Change[]) => attempt(() => s.call('links.set', { changes }))

/** Opens the lamps of a switch, or the switch of a lamp */
export const openLinks = (s: Session, id: string, gang = 0) => openSheet((close) => <LinksSheet s={s} id={id} gang={gang} close={close} />)

function LinksSheet({ s, id, gang, close }: { s: Session; id: string; gang: number; close: () => void }) {
  s.rev.value
  const item = find(s, id)
  if (!item) return null
  const lamp = isLamp(item.typeId)
  return (
    <Sheet title={lamp ? tr('Switch of the lamp', 'مفتاح اللمبة') : tr('Lamps of the switch', 'لمبات المفتاح')} close={close} tall
      left={<button class="textbtn" disabled={!s.canUndo} onClick={() => s.undo()}>{tr('Undo', 'تراجع')}</button>}
      right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      <div class="linkhead">
        <SymbolIcon type={item.typeId} size={40} color={itemColor(item)} />
        <div class="t"><b>{itemType(item.typeId).title}</b><small><span dir="ltr">{item.code}</span>{roomName(s, item) && ` · ${roomName(s, item)}`}</small></div>
      </div>
      {lamp ? <LampSide s={s} item={item} /> : <SwitchSide s={s} item={item} first={gang} />}
    </Sheet>
  )
}

/** Something to choose, with its sign and a tick */
function Pick({ s, item, title, note, warn, on, act }: { s?: Session; item?: Item; title: preact.ComponentChildren; note?: string; warn?: boolean; on: boolean; act: () => void }) {
  return (
    <button class={cls('row', 'linkrow', on && 'on')} aria-pressed={on} onClick={act}>
      {item && s && <SymbolIcon type={item.typeId} size={30} color={itemColor(item)} />}
      <span class="rowlabel"><span>{title}</span>{note && <small class={warn ? 'warn' : ''}>{note}</small>}</span>
      <i class="check">{on && <Icon name="check" size={15} stroke={3} />}</i>
    </button>
  )
}

/** Lamps that stay dark for want of a run */
function RunsAlert({ s, lamps }: { s: Session; lamps: LampNow[] }) {
  if (!lamps.length) return null
  return (
    <div class="lightalert linkalert">
      <b><Icon name="warning" size={17} />{lamps[0].title}</b>
      <p>{codes(s, lamps.map((l) => l.id))} <small>{lamps[0].fix}</small></p>
      <div class="hrow"><button class="btn primary small" onClick={() => layRuns(s, 'electrical')}><Icon name="route" size={17} />{tr('Lay the runs', 'مدّ الخطوط تلقائيًا')}</button></div>
    </div>
  )
}

function SwitchSide({ s, item, first }: { s: Session; item: Item; first: number }) {
  const [chosen, setChosen] = useState(first)
  const [others, setOthers] = useState(false)
  const circuits = circuitsOf()
  const w = circuits.switches.find((x) => x.id === item.id)
  if (!w) return null
  const count = w.gangs.length, g = Math.min(chosen, count - 1)
  const on = new Set(lampsOn(w, g)), all = new Set(w.gangs.flatMap((_, k) => lampsOn(w, k)))
  const lamps = s.design.items.filter((i) => isLamp(i.typeId))
  const known = new Set(s.plan.rooms.map((r) => r.id))
  const here = lamps.filter((i) => i.roomId === item.roomId)
  const far = lamps.filter((i) => i.roomId !== item.roomId)
  const showFar = others || far.some((i) => all.has(i.id))
  const groups = showFar ? [...s.plan.rooms.map((r) => ({ name: r.name, lamps: far.filter((i) => i.roomId === r.id) })), { name: tr('Elsewhere', 'أماكن أخرى'), lamps: far.filter((i) => !i.roomId || !known.has(i.roomId)) }].filter((x) => x.lamps.length) : []
  const pick = (i: Item) => {
    const info = circuits.lamps.find((l) => l.id === i.id), mine = on.has(i.id)
    const bad = mine && !!info?.problem
    return (
      <Pick key={i.id} s={s} item={i} on={mine} warn={bad} title={<>{itemType(i.typeId).title} <span class="code" dir="ltr">{i.code}</span></>}
        note={bad ? info?.title : mine ? tr('Works from this button', 'تعمل من هذا الزر') : info?.from}
        act={() => give(s, [{ lamps: [i.id], to: mine ? 'none' : item.id, gang: g }])} />
    )
  }
  const dark = circuits.lamps.filter((l) => all.has(l.id) && l.problem)
  return (
    <>
      {count > 1 && (
        <div class="linkbuttons">
          <Segmented value={g} onChange={setChosen} options={w.gangs.map((_, k): [number, preact.ComponentChildren] => [k, <span class="gangtab"><b>{buttonName(k)}</b><small dir="auto">{lampsOn(w, k).length ? tr(`${lampsOn(w, k).length} lamps`, `${lampsOn(w, k).length} لمبة`) : tr('no lamps', 'بدون لمبات')}</small></span>])} />
        </div>
      )}
      <RunsAlert s={s} lamps={dark} />
      {w.partners.length > 0 && <p class="note linknote">{tr(`Two-way with ${codes(s, w.partners)}: the same lamps work from both.`, `مفتاح سلم مع ${codes(s, w.partners)}: نفس اللمبات تعمل من المفتاحين.`)}</p>}
      <Section title={count > 1 ? tr(`${buttonName(g)} works`, `${buttonName(g)} يشغّل`) : tr('The switch works', 'المفتاح يشغّل')}
        footer={tr('Tap a lamp to put it on the button, and again to take it off.', 'اضغط على اللمبة لتعمل من هذا الزر، ومرة أخرى لإزالتها منه.')}>
        {here.map(pick)}
        {!here.length && <div class="pad note">{tr('No lamps in this room', 'لا توجد لمبات في هذه الغرفة')}</div>}
        {!showFar && far.length > 0 && <Row icon="plus" label={tr(`Lamps of other rooms (${far.length})`, `لمبات الغرف الأخرى (${far.length})`)} onClick={() => setOthers(true)} />}
      </Section>
      {groups.map((x) => <Section key={x.name} title={x.name}>{x.lamps.map(pick)}</Section>)}
      {lamps.length > 0 && (
        <Section title={tr('Quick choices', 'اختيار سريع')}>
          {here.length > 0 && <Row icon="light" label={count > 1 ? tr('All lamps of the room on this button', 'كل لمبات الغرفة على هذا الزر') : tr('All lamps of the room', 'كل لمبات الغرفة')} disabled={here.every((i) => on.has(i.id))} onClick={() => give(s, [{ lamps: here.map((i) => i.id), to: item.id, gang: g }])} />}
          {count > 1 && <Row icon="sparkles" label={<>{tr('Share the lamps out over the buttons', 'توزيع اللمبات على الأزرار')}<small>{tr('A lamp or a kind of lamp to each button', 'لكل زر لمبة أو نوع من اللمبات')}</small></>} onClick={() => attempt(() => s.call('links.spread', { id: item.id }))} />}
          {lamps.some((i) => i.light?.switchId === item.id) && <Row icon="undo" label={tr('Back to automatic', 'الرجوع للاختيار التلقائي')} onClick={() => attempt(() => s.call('links.automatic', { id: item.id }))} />}
        </Section>
      )}
    </>
  )
}

function LampSide({ s, item }: { s: Session; item: Item }) {
  const circuits = circuitsOf()
  const info = circuits.lamps.find((l) => l.id === item.id)
  const picked = item.light?.switchId, auto = !picked && !item.light?.noSwitch
  const order = (i?: Item) => (i?.roomId === item.roomId ? -1 : s.plan.rooms.findIndex((r) => r.id === i?.roomId))
  const switches = circuits.switches.map((w) => ({ w, i: find(s, w.id)! })).filter((x) => x.i).sort((a, b) => order(a.i) - order(b.i))
  const to = (id: string, gang?: number) => give(s, [{ lamps: [item.id], to: id, gang }])
  return (
    <>
      <RunsAlert s={s} lamps={info?.problem && info.problem !== 'unlinked' ? [info] : []} />
      <Section title={tr('Works from', 'تعمل من')}>
        <Pick title={tr('Automatic', 'تلقائي')} note={auto && info?.switches.length ? tr(`The switch its wires come from: ${info.from}`, `المفتاح الذي يصل منه السلك: ${info.from}`) : tr('The switch its wires come from', 'المفتاح الذي يصل منه السلك')} on={auto} act={() => to('auto')} />
        <Pick title={tr('No switch', 'بدون مفتاح')} on={!!item.light?.noSwitch} act={() => to('none')} />
      </Section>
      {switches.map(({ w, i }) => {
        const mine = !auto && !!info && info.switches.includes(w.id)
        const others = (g: number) => lampsOn(w, g).filter((id) => id !== item.id)
        const note = (g: number) => (others(g).length ? tr(`with ${codes(s, others(g))}`, `مع ${codes(s, others(g))}`) : tr('no other lamps', 'لا توجد لمبات أخرى'))
        const title = <>{itemType(i.typeId).title} <span class="code" dir="ltr">{i.code}</span></>
        const now = auto && info?.switches[0] === w.id
        const place = [roomName(s, i), now ? tr('works it now', 'تعمل منه الآن') : ''].filter(Boolean).join(' · ')
        if (w.gangs.length < 2) return <Section key={w.id}><Pick s={s} item={i} title={title} note={[place, note(0)].join(' · ')} on={mine} act={() => to(w.id)} /></Section>
        return (
          <Section key={w.id}>
            <div class="row"><SymbolIcon type={i.typeId} size={30} color={itemColor(i)} /><span class="rowlabel">{title}<small>{place}</small></span></div>
            {w.gangs.map((_, g) => <Pick key={g} title={buttonName(g)} note={note(g)} on={mine && info?.gang === g} act={() => to(w.id, g)} />)}
          </Section>
        )
      })}
      {!switches.length && <p class="note linknote">{tr('There are no light switches in this project yet.', 'لا توجد مفاتيح إضاءة في هذا المشروع بعد.')}</p>}
    </>
  )
}

/** For an element's card: what the switch works, or where the lamp is worked from; opens the choice */
export function LinkLine({ s, item }: { s: Session; item: Item }) {
  const lamp = isLamp(item.typeId)
  if (!lamp && !isLightSwitch(item.typeId)) return null
  const circuits = circuitsOf()
  const line = (lead: string, text: string, warn: boolean, gang = 0) => (
    <button class="linkline" key={gang} onClick={() => openLinks(s, item.id, gang)}>
      <Icon name={lamp ? 'toggle' : 'light'} size={18} />
      <span class="t"><small>{lead}</small><b>{text}</b></span>
      {warn && <span class="warn"><Icon name="warning" size={17} /></span>}
      <span class="chev"><Icon name={forwardIcon} size={17} /></span>
    </button>
  )
  if (lamp) {
    const info = circuits.lamps.find((l) => l.id === item.id)
    return info ? <div class="linklines">{line(tr('Works from', 'تعمل من'), info.from, !!info.problem)}</div> : null
  }
  const w = circuits.switches.find((x) => x.id === item.id)
  if (!w) return null
  const broken = (ids: string[]) => circuits.lamps.some((l) => ids.includes(l.id) && l.problem)
  return (
    <div class="linklines">
      {w.gangs.map((_, g) => {
        const ids = lampsOn(w, g)
        return line(w.gangs.length > 1 ? tr(`${buttonName(g)} works`, `${buttonName(g)} يشغّل`) : tr('Works', 'يشغّل'), ids.length ? codes(s, ids) : tr('Choose its lamps', 'اختر اللمبات'), broken(ids), g)
      })}
    </div>
  )
}

/** For the actions of an element's card */
export function LinkButton({ s, item }: { s: Session; item: Item }) {
  const lamp = isLamp(item.typeId)
  if (!lamp && !isLightSwitch(item.typeId)) return null
  return <button class="btn small" onClick={() => openLinks(s, item.id)}><Icon name={lamp ? 'toggle' : 'light'} size={17} />{lamp ? tr('Switch', 'المفتاح') : tr('Lamps', 'اللمبات')}</button>
}
