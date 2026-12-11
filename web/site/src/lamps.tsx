// The light of a lamp: watts, lumens, colour, how it spreads, the switch that works it
import { useEffect, useRef, useState } from 'preact/hooks'
import { call, itemType } from './core'
import { itemColor } from './forms'
import { tr } from './i18n'
import type { Curve } from './ies'
import { chooseFile, lightFile, loadLights, Polar } from './ies'
import type { Item, LightSpec } from './model'
import { isLamp, isLightSwitch } from './model'
import { SymbolIcon } from './shapes'
import type { Session } from './state'
import { attempt, cls, Icon, IconButton, NumberField, openMenu, openSheet, Row, Section, Segmented, Select, Sheet, toast, Toggle } from './ui'

interface Choice { id: string; title: string; value: number; second: number }
export interface Choices { bulbs: Choice[]; tones: Choice[]; beams: Choice[]; shapes: Choice[]; moments: Choice[] }
let known: Choices | null = null
export const choices = (): Choices => (known ??= call<Choices>('light.choices'))

interface Preview {
  curve: Curve; beam: number; field: number; peak: number; swatch: string; efficacy: number
  cone: { height: number; lux: number; beam: number; field: number }[]; missing: boolean
}

/** A lamp's settings: its own, else the usual ones of its type */
export const specOf = (item: Item): LightSpec => item.light ?? call<LightSpec>('light.spec', { id: item.id })

/** Colour of white light, for swatches */
export function whiteOf(kelvin: number): string {
  const t = Math.min(120, Math.max(15, kelvin / 100))
  const c = (v: number) => Math.round(Math.min(255, Math.max(0, v)))
  const r = t <= 66 ? 255 : 329.7 * Math.pow(t - 60, -0.1332)
  const g = t <= 66 ? 99.47 * Math.log(t) - 161.12 : 288.12 * Math.pow(t - 60, -0.0755)
  const b = t >= 66 ? 255 : t <= 19 ? 0 : 138.52 * Math.log(t - 10) - 305.04
  return '#' + [r, g, b].map((v) => c(v).toString(16).padStart(2, '0')).join('')
}

export function Slider({ label, value, text, min, max, step = 1, onChange, disabled, track }: {
  label: string; value: number; text: string; min: number; max: number; step?: number; onChange: (v: number) => void; disabled?: boolean; track?: string
}) {
  return (
    <label class={cls('row', 'sliderrow', disabled && 'off')}>
      <span class="rowlabel">{label}</span>
      <b class="num" dir="auto">{text}</b>
      <input type="range" dir="ltr" min={min} max={max} step={step} value={value} disabled={disabled} class={track ? 'colored' : ''} style={track ? { '--track': track } : undefined} onInput={(e) => onChange(Number(e.currentTarget.value))} />
    </label>
  )
}

function Amount({ label, unit, value, onChange, digits = 0, max = 100000 }: { label: string; unit: string; value: number; onChange: (v: number) => void; digits?: number; max?: number }) {
  return <div class="row"><span class="rowlabel">{label}</span><NumberField label={label} value={value} digits={digits} min={0} max={max} onChange={onChange} /><span class="unit">{unit}</span></div>
}

/** Sets the light of some lamps; a series of quick changes is one undo step */
let lastEdit = { at: 0, key: '' }
function setLight(s: Session, ids: string[], change: (spec: LightSpec, item: Item) => LightSpec | undefined) {
  const key = ids.join()
  const fresh = performance.now() - lastEdit.at > 1500 || lastEdit.key !== key
  const specs = new Map(s.design.items.filter((i) => ids.includes(i.id)).map((i) => [i.id, change(structuredClone(specOf(i)), i)]))
  s.edit((d) => {
    for (const i of d.design.items) {
      if (!specs.has(i.id)) continue
      const spec = specs.get(i.id)
      if (spec) i.light = spec
      else delete i.light
    }
  }, { remember: fresh })
  lastEdit = { at: performance.now(), key }
}

export const openLamp = (s: Session, id: string) => openSheet((close) => (
  <Sheet title={tr('Light settings', 'إعدادات الإضاءة')} close={close} tall><div class="lampsheet"><LampPanel s={s} id={id} /></div></Sheet>
))

export function LampPanel({ s, id, close }: { s: Session; id: string; close?: () => void }) {
  s.rev.value
  const item = s.design.items.find((i) => i.id === id)
  const [draft, setDraft] = useState<LightSpec | null>(null)
  const [, ready] = useState(0)
  const timer = useRef(0)
  useEffect(() => { void loadLights(s.project.id).then(() => ready(1)) }, [s])
  useEffect(() => {
    setDraft(null)
    return () => clearTimeout(timer.current)
  }, [id])
  if (!item || !isLamp(item.typeId)) return null
  const spec = draft ?? specOf(item)
  const type = itemType(item.typeId)
  const room = s.plan.rooms.find((r) => r.id === item.roomId)
  const view = attempt(() => call<Preview>('light.preview', { spec }))

  /** Shown at once, written to the project a little later */
  const set = (part: Partial<LightSpec>) => {
    const next = { ...spec, ...part }
    for (const k of Object.keys(part) as (keyof LightSpec)[]) if (part[k] === undefined) delete next[k]
    setDraft(next)
    clearTimeout(timer.current)
    timer.current = window.setTimeout(() => {
      attempt(() => setLight(s, [id], () => next))
      setDraft(null)
    }, 140)
  }
  const take = (file: string) => {
    const next = attempt(() => call<LightSpec>(`light.follow:${file}`, { spec }))
    if (next) set(next)
  }
  const same = s.design.items.filter((i) => i.id !== id && i.typeId === item.typeId)
  const nearby = same.filter((i) => i.roomId === item.roomId)
  const copyTo = (list: Item[]) => {
    const { switchId: _, gang: __, ...rest } = spec
    setLight(s, list.map((i) => i.id), (_spec, i) => ({ ...rest, switchId: i.light?.switchId, gang: i.light?.gang }))
    toast(tr(`Applied to ${list.length} lamps`, `تم التطبيق على ${list.length} لمبة`))
  }
  const more = (e: MouseEvent) => openMenu(e, [
    { label: tr(`Apply to the same lamps in the room (${nearby.length})`, `تطبيق على نفس النوع في الغرفة (${nearby.length})`), icon: 'duplicate', disabled: !nearby.length, action: () => copyTo(nearby) },
    { label: tr(`Apply to the same lamps in the project (${same.length})`, `تطبيق على نفس النوع في المشروع (${same.length})`), icon: 'layers', disabled: !same.length, action: () => copyTo(same) },
    { label: tr('Back to the usual settings', 'الرجوع للإعدادات المعتادة'), icon: 'undo', disabled: !item.light, action: () => { setDraft(null); setLight(s, [id], () => undefined) } },
  ])
  const list = choices()
  const file = spec.ies ? lightFile(spec.ies) : undefined
  const switches = s.design.items.filter((i) => isLightSwitch(i.typeId))
  const chosen = spec.switchId ? switches.find((i) => i.id === spec.switchId) : undefined
  const gangs = chosen?.typeId === 'el.sw2' ? 2 : chosen?.typeId === 'el.sw3' ? 3 : 1
  const bulb = list.bulbs.find((b) => b.value === spec.watts && b.second === spec.lumens)
  const beam = list.beams.find((b) => b.value === spec.beam && b.second === spec.field)
  const kelvins = `linear-gradient(to right, ${[1800, 2700, 3500, 4500, 5500, 6500, 8000].map(whiteOf).join(',')})`
  const switchOptions: [string, string][] = [['', tr('Automatic', 'تلقائي')]]
  for (const w of switches) switchOptions.push([w.id, `${w.code} · ${s.plan.rooms.find((r) => r.id === w.roomId)?.name ?? itemType(w.typeId).title}`])
  const gangOptions: [string, string][] = [['', tr('Automatic', 'تلقائي')]]
  for (let g = 0; g < gangs; g++) gangOptions.push([String(g), tr(`Button ${g + 1}`, `الزر ${g + 1}`)])
  const bulbOptions: [string, string][] = [['', tr('Custom', 'مخصّص')], ...list.bulbs.map((b): [string, string] => [b.id, b.title])]
  return (
    <>
      <div class="head">
        <span class="lampicon" style={{ '--lamp': spec.color ?? whiteOf(spec.kelvin) }}><SymbolIcon type={item.typeId} size={36} color={itemColor(item)} /></span>
        <div class="t"><b>{type.title}</b><small>{[item.code, room?.name].filter(Boolean).join(' · ')}</small></div>
        <IconButton icon="duplicate" label={tr('Apply to other lamps', 'تطبيق على لمبات أخرى')} onClick={more} />
        {close && <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />}
      </div>

      <Section title={tr('Power and light', 'القدرة وشدة الإضاءة')}>
        <Select label={tr('Ready-made lamp', 'لمبة جاهزة')} value={bulb?.id ?? ''} options={bulbOptions}
          onChange={(v) => { const b = list.bulbs.find((x) => x.id === v); if (b) set({ watts: b.value, lumens: b.second }) }} />
        <Amount label={tr('Power', 'القدرة')} unit={tr('W', 'واط')} digits={1} max={2000} value={spec.watts} onChange={(watts) => set({ watts })} />
        <Amount label={tr('Light', 'شدة الإضاءة')} unit={tr('lm', 'لومن')} value={spec.lumens} onChange={(lumens) => set({ lumens })} />
        <Row label={tr('Efficacy', 'الكفاءة')} detail={`${Math.round(view?.efficacy ?? 0)} ${tr('lm/W', 'لومن/واط')}`} />
        <Slider label={tr('Dimming', 'خفض الإضاءة')} value={Math.round(spec.level * 100)} text={`${Math.round(spec.level * 100)}%`} min={0} max={100} step={5} onChange={(v) => set({ level: v / 100 })} />
      </Section>

      <Section title={tr('Colour of light', 'لون الضوء')}>
        <div class="chiprow">
          {list.tones.map((t) => <button class={cls('chip', 'small', !spec.color && spec.kelvin === t.value && 'on')} key={t.id} onClick={() => set({ kelvin: t.value, color: undefined })}><i class="dot" style={{ background: whiteOf(t.value) }} />{t.title}</button>)}
        </div>
        <Slider label={tr('Colour temperature', 'حرارة اللون (كلفن)')} value={spec.kelvin} text={`${Math.round(spec.kelvin)} K`} min={1800} max={8000} step={100} track={kelvins} disabled={!!spec.color} onChange={(kelvin) => set({ kelvin })} />
        <Toggle label={tr('Coloured light (RGB)', 'ضوء ملوّن (RGB)')} value={!!spec.color} onChange={(on) => set({ color: on ? '#4d7dff' : undefined })} />
        {spec.color && <label class="row"><span class="rowlabel">{tr('Colour', 'اللون')}</span><input type="color" value={spec.color} onInput={(e) => set({ color: e.currentTarget.value })} /></label>}
        <Slider label={tr('True colours (CRI)', 'أمانة الألوان (CRI)')} value={spec.cri} text={String(spec.cri)} min={60} max={100} step={1} onChange={(cri) => set({ cri })} />
      </Section>

      <Section title={tr('How the light spreads', 'توزيع الضوء')}
        footer={view?.missing ? <span style={{ color: 'var(--orange)' }}>{tr('This lamp’s file is not in the library; its angles are used instead.', 'ملف هذه اللمبة غير موجود في المكتبة؛ تُستخدم زواياها بدلًا منه.')}</span> : undefined}>
        <div class="pad">
          <Segmented value={spec.ies ? 'file' : 'angles'} onChange={(v) => { if (v === 'angles') set({ ies: undefined }); else chooseFile(s, spec.ies, take) }}
            options={[['angles', tr('By angles', 'بالزوايا')], ['file', tr('From a file (IES)', 'من ملف IES')]]} />
        </div>
        {spec.ies && <Row icon="library" label={<><span dir="auto">{file?.name ?? spec.ies}</span><small>{tr('Change the file', 'تغيير الملف')}</small></>} chevron onClick={() => chooseFile(s, spec.ies, take)} />}
        {!spec.ies && <>
          <div class="pad">
            <Segmented value={spec.shape} small options={list.shapes.map((x): [LightSpec['shape'], string] => [x.id as LightSpec['shape'], x.title])}
              onChange={(shape) => set(shape === 'round' ? { shape, beam: 360, field: 360 } : spec.beam > 170 ? { shape, beam: 90, field: 135 } : { shape })} />
          </div>
          {spec.shape !== 'round' && <>
            <div class="chiprow">{list.beams.map((b) => <button class={cls('chip', 'small', beam?.id === b.id && 'on')} key={b.id} onClick={() => set({ beam: b.value, field: b.second })}>{b.title}</button>)}</div>
            <Slider label={tr('Beam angle', 'زاوية الضوء')} value={spec.beam} text={`${Math.round(spec.beam)}°`} min={5} max={160}
              onChange={(v) => set({ beam: v, field: Math.min(175, Math.max(v * 1.05, spec.field * (v / Math.max(spec.beam, 1)))) })} />
            <Slider label={tr('Spread (edge softness)', 'انتشار الضوء (نعومة الحواف)')} value={Math.round(spec.field)} text={`${Math.round(spec.field)}°`} min={Math.ceil(spec.beam * 1.05)} max={175} onChange={(field) => set({ field })} />
          </>}
        </>}
        {view && (
          <div class="pad lightview">
            <Polar curve={view.curve} size={132} color={spec.color ?? '#ffb43d'} labels />
            <table class="cone">
              <thead><tr><th>{tr('Distance', 'المسافة')}</th><th>{tr('Lux', 'لوكس')}</th><th>{tr('Circle', 'القطر')}</th></tr></thead>
              <tbody>{view.cone.map((c) => <tr key={c.height}><td>{c.height} {tr('m', 'م')}</td><td>{Math.round(c.lux)}</td><td>{c.beam > 0 && c.beam < 20 ? `${c.beam.toFixed(2)} ${tr('m', 'م')}` : '—'}</td></tr>)}</tbody>
            </table>
          </div>
        )}
      </Section>

      <Section title={tr('Direction', 'اتجاه الضوء')}>
        <Slider label={tr('Tilt', 'الميل')} value={spec.tilt} text={`${Math.round(spec.tilt)}°`} min={0} max={90} step={5} onChange={(tilt) => set({ tilt })} />
        <Slider label={tr('Turn', 'الدوران')} value={spec.turn} text={`${Math.round(spec.turn)}°`} min={0} max={355} step={5} disabled={!spec.tilt} onChange={(turn) => set({ turn })} />
      </Section>

      <Section title={tr('Switch', 'المفتاح')} footer={chosen ? tr('Lay the runs again so that the wires follow.', 'أعد مدّ الخطوط لتصل الأسلاك إلى المفتاح المختار.') : tr('Automatic: the switch its wires come from.', 'تلقائي: المفتاح الذي يصل منه السلك.')}>
        <Select label={tr('Worked by', 'تعمل من')} value={chosen?.id ?? ''} options={switchOptions} onChange={(v) => set({ switchId: v || undefined, gang: undefined })} />
        {gangs > 1 && <Select label={tr('Button', 'الزر')} value={spec.gang === undefined ? '' : String(spec.gang)} options={gangOptions} onChange={(v) => set({ gang: v === '' ? undefined : Number(v) })} />}
      </Section>

      <Section title={tr('More', 'إعدادات أخرى')}>
        <Slider label={tr('Upkeep (dust and age)', 'معامل الصيانة (الأتربة والعمر)')} value={Math.round(spec.maintenance * 100)} text={`${Math.round(spec.maintenance * 100)}%`} min={50} max={100} step={5} onChange={(v) => set({ maintenance: v / 100 })} />
        <Row icon="duplicate" label={tr('Apply to other lamps', 'تطبيق على لمبات أخرى')} chevron onClick={more} />
      </Section>
    </>
  )
}

/** For an element's card: opens its light settings */
export function LightButton({ s, item }: { s: Session; item: Item }) {
  if (!isLamp(item.typeId)) return null
  return <button class="btn small" onClick={() => openLamp(s, item.id)}><Icon name="light" size={17} />{tr('Light', 'الإضاءة')}</button>
}
