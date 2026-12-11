// The project's lighting: lamps at their places, worked by their switches and lighting only when their runs are laid,
// the time of day, and how much light each room gets
import { useEffect, useMemo, useRef, useState } from 'preact/hooks'
import { call, callBytes, CoreError, itemType } from './core'
import { itemColor, layRuns } from './forms'
import { tr } from './i18n'
import { loadLights, openLibrary } from './ies'
import { choices, LampPanel, openLamp, Slider, whiteOf } from './lamps'
import type { Beam, LampLook, SwitchDot } from './lightscene'
import { LightStage, luxSteps } from './lightscene'
import type { Item, LightSpec, Vec3 } from './model'
import { centroid, isLamp, isLightSwitch, pointInPolygon, sub } from './model'
import { SymbolIcon } from './shapes'
import type { Session } from './state'
import { attempt, cls, Icon, IconButton, message, openMenu, saveFile, Section, Toggle, useWide } from './ui'
import { owner, toPlan } from './view3d'

/** Which switches are off, the dimmers and the time of day: kept in the browser, not in the project */
interface LightState { off: string[]; levels: Record<string, number>; hour: number; daylight: number; needsRuns: boolean }
interface ViewState { gain: number; ceiling: boolean; halo: boolean; cones: boolean }

interface LampNow { id: string; level: number; problem?: string; title?: string; fix?: string; switches: string[]; gang: number; spec: LightSpec; swatch: string }
interface SwitchNow { id: string; gangs: string[][]; problem?: string; title?: string; fix?: string; partners: string[] }
interface Circuits { lamps: LampNow[]; switches: SwitchNow[] }
interface RoomLight {
  id: string; name: string; area: number; lamps: number; working: number; watts: number; lumens: number; average: number; lowest: number; highest: number
  now: number; wanted: number; wattsPerMetre: number; verdict: 'low' | 'good' | 'high'
}

const firstState: LightState = { off: [], levels: {}, hour: 16, daylight: 1, needsRuns: true }
const firstView: ViewState = { gain: 1, ceiling: false, halo: true, cones: false }

function kept<T extends object>(key: string, first: T): [T, (part: Partial<T>) => void] {
  const [value, set] = useState<T>(() => {
    try {
      return { ...first, ...JSON.parse(localStorage.getItem(key) ?? '{}') }
    } catch {
      return first
    }
  })
  const latest = useRef(value)
  latest.current = value
  return [value, (part) => {
    const next = { ...latest.current, ...part }
    latest.current = next
    localStorage.setItem(key, JSON.stringify(next))
    set(next)
  }]
}

const keyOf = (id: string, gang: number) => `${id}/${gang}`

/** "9:30 م" */
function hourText(h: number): string {
  const m = Math.round(h * 60) % 1440, hour = Math.floor(m / 60)
  return `${hour % 12 || 12}:${String(m % 60).padStart(2, '0')} ${hour < 12 ? tr('AM', 'ص') : tr('PM', 'م')}`
}

/** How many points light is worked out at: fewer on a phone */
const points = () => (matchMedia('(pointer: coarse)').matches || (navigator.hardwareConcurrency ?? 8) < 6 ? 45_000 : 100_000)

/** Runs the core's work in small pieces, and shows what it has so far */
class Engine {
  private timer = 0
  private loaded = false
  private turn = 0
  private shown = 0
  private gone = false
  state: LightState

  constructor(private s: Session, private stage: LightStage, state: LightState, private report: (progress: number) => void) {
    this.state = state
  }

  async start() {
    const turn = ++this.turn
    try {
      const r = call<{ points: number; progress: number; same: boolean }>('lighting.start', { state: this.state, points: points() })
      if (!r.same || !this.loaded) {
        const finishes = new Map(this.s.design.finishes.map((f) => [f.roomId, f.floor]))
        await this.stage.load(callBytes('lighting.glb'), finishes, this.s.plan)
        if (this.gone || turn !== this.turn) return
        this.loaded = true
      }
      this.paint()
      this.run()
    } catch (e) {
      console.warn('lighting', e)
      this.report(1)
    }
  }

  /** The switches or the time of day changed */
  change(state: LightState) {
    this.state = state
    if (!this.loaded) return
    this.paint()
    this.run()
  }

  private paint() {
    if (this.gone) return
    try {
      const bytes = callBytes('lighting.colors', { state: this.state })
      const sky = call<{ background: string }>('lighting.day', { state: this.state })
      this.stage.setLight(new Float32Array(bytes.buffer, bytes.byteOffset, bytes.byteLength / 4))
      this.stage.setSky(sky.background)
      this.shown = performance.now()
    } catch (e) {
      // The core started again: from the beginning
      if (e instanceof CoreError) setTimeout(() => void this.start(), 300)
    }
  }

  private run() {
    clearTimeout(this.timer)
    const tick = () => {
      if (this.gone) return
      let progress = 1
      try {
        progress = call<{ progress: number }>('lighting.step', { ms: 28 }).progress
      } catch (e) {
        console.warn('lighting', e)
        if (!(e instanceof CoreError)) setTimeout(() => void this.start(), 500)
      }
      if (progress >= 1 || performance.now() - this.shown > 700) this.paint()
      this.report(progress)
      if (progress < 1) this.timer = window.setTimeout(tick, 4)
    }
    this.timer = window.setTimeout(tick, 4)
  }

  stop() {
    this.gone = true
    clearTimeout(this.timer)
  }
}

type Panel = 'switches' | 'view' | 'report' | 'lamp' | null

export function Lighting({ s, room, openTrade }: { s: Session; room: string | null; openTrade: () => void }) {
  const rev = s.rev.value
  const wide = useWide()
  const canvas = useRef<HTMLCanvasElement>(null)
  const stage = useRef<LightStage | null>(null)
  const engine = useRef<Engine | null>(null)
  const [state, setState] = kept<LightState>(`lighting/${s.project.id}`, firstState)
  const [view, setView] = kept<ViewState>('lighting.view', firstView)
  const [progress, setProgress] = useState(0)
  const [panel, setPanel] = useState<Panel>(wide ? 'switches' : null)
  const [lamp, setLamp] = useState<string | null>(null)
  const [map, setMap] = useState(false)
  const [inside, setInside] = useState(false)
  const [failed, setFailed] = useState(false)
  const done = progress >= 1

  const circuits = useMemo<Circuits>(() => attempt(() => call<Circuits>('lighting.circuits', { state })) ?? { lamps: [], switches: [] }, [rev, state])
  const day = useMemo(() => attempt(() => call<{ share: number }>('lighting.day', { state })), [state])
  const report = useMemo(() => (done && panel === 'report' ? attempt(() => call<RoomLight[]>('lighting.report', { state })) : null), [done, panel, rev, state])
  const latest = useRef({ circuits, state, panel })
  latest.current = { circuits, state, panel }

  // MARK: The scene

  useEffect(() => {
    let st: LightStage
    try {
      st = new LightStage(canvas.current!)
    } catch (e) {
      console.warn(e)
      setFailed(true)
      return
    }
    stage.current = st
    st.setGain(view.gain)
    st.showCeilings(view.ceiling)
    st.onTap = (hits) => tap.current(hits)
    const e = new Engine(s, st, latest.current.state, setProgress)
    engine.current = e
    let gone = false
    void loadLights(s.project.id).then(() => { if (!gone) void e.start() })
    return () => {
      gone = true
      e.stop()
      engine.current = null
      stage.current = null
      st.dispose()
    }
  }, [s])

  const first = useRef(true)
  useEffect(() => {
    if (first.current) {
      first.current = false
      return
    }
    const t = setTimeout(() => void engine.current?.start(), 80)
    return () => clearTimeout(t)
  }, [rev])
  useEffect(() => engine.current?.change(state), [state])
  useEffect(() => stage.current?.setGain(view.gain), [view.gain])
  useEffect(() => stage.current?.showCeilings(view.ceiling), [view.ceiling])
  useEffect(() => { stage.current?.showMap(map); engine.current?.change(latest.current.state) }, [map])
  useEffect(() => stage.current?.choose(panel === 'lamp' ? lamp : null), [lamp, panel, done])
  useEffect(() => {
    const looks: LampLook[] = circuits.lamps.map((l) => ({
      id: l.id, level: l.level * l.spec.level, color: l.spec.color ?? whiteOf(l.spec.kelvin), lumens: l.spec.lumens, beam: l.spec.beam, shape: l.spec.shape,
    }))
    const beams = progress > 0 ? attempt(() => call<Beam[]>('lighting.beams')) ?? [] : []
    const lit = new Set(circuits.lamps.filter((l) => l.level > 0).map((l) => l.id))
    const dots: SwitchDot[] = circuits.switches.flatMap((w) => {
      const item = s.design.items.find((i) => i.id === w.id)
      if (!item) return []
      const n = s.plan.walls.find((x) => x.id === item.wallId)?.outward ?? { x: 0, y: 0 }
      return [{ id: w.id, at: { x: item.position.x - n.x * 0.03, y: item.position.y - n.y * 0.03, z: item.position.z }, on: w.gangs.some((g) => g.some((id) => lit.has(id))) }]
    })
    stage.current?.setLamps(looks, beams, dots, { halo: view.halo, cones: view.cones })
  }, [circuits, view.halo, view.cones, progress > 0, done])

  // MARK: Switches

  const keysOf = (w: SwitchNow) => w.gangs.map((_, g) => keyOf(w.id, g))
  const flip = (id: string, gang: number) => {
    const key = keyOf(id, gang), off = new Set(latest.current.state.off)
    if (off.has(key)) off.delete(key)
    else off.add(key)
    setState({ off: [...off] })
  }
  const all = (on: boolean) => {
    const off = new Set<string>()
    if (!on) {
      const seen = new Set<string>()
      for (const w of circuits.switches) {
        // One end of a two-way pair is enough
        if (w.partners.some((p) => seen.has(p))) continue
        seen.add(w.id)
        for (const k of keysOf(w)) off.add(k)
      }
    }
    setState({ off: [...off] })
  }

  const tap = useRef<(hits: import('three').Intersection[]) => void>(() => {})
  tap.current = (hits) => {
    for (const h of hits) {
      const d = owner(h.object)
      if (!d || (d.type === 'ceiling' && !h.object.visible)) continue
      if (d.type === 'trade element') {
        const item = s.design.items.find((i) => i.id === d.id)
        if (item && isLightSwitch(item.typeId)) return tapSwitch(item, toPlan(h.point))
        if (item && isLamp(item.typeId)) {
          setLamp(item.id)
          return setPanel('lamp')
        }
      }
      // Walking about a room: to the spot of the floor tapped
      if (stage.current?.inside && d.type === 'floor') {
        const p = toPlan(h.point)
        return stage.current.stand(p)
      }
      if (d.type !== 'trade element') break
    }
    if (latest.current.panel === 'lamp') setPanel(wide ? 'switches' : null)
  }
  const tapSwitch = (item: Item, at: Vec3) => {
    const w = circuits.switches.find((x) => x.id === item.id)
    if (!w) return
    const wall = s.plan.walls.find((x) => x.id === item.wallId)
    let gang = 0
    if (w.gangs.length > 1 && wall) {
      // The button under the finger
      const n = { x: -wall.outward.x, y: -wall.outward.y }, p = sub(at, item.position)
      const width = itemType(item.typeId).size?.x ?? 0.1
      gang = Math.min(w.gangs.length - 1, Math.max(0, Math.floor(((p.x * n.y - p.y * n.x) / width + 0.5) * w.gangs.length)))
    }
    if (w.problem && state.needsRuns) void message(item.code, `${w.title}\n${w.fix ?? ''}`)
    else if (!w.gangs[gang].length) void message(item.code, tr('No lamps on this button yet. Lay the runs to join it to its lamps.', 'لا توجد لمبات على هذا الزر. مدّ الخطوط لتوصيله باللمبات.'))
    flip(item.id, gang)
  }

  const walk = (e: MouseEvent) => {
    if (inside) {
      setInside(false)
      return stage.current?.overview(s.plan)
    }
    const enter = (id: string) => {
      const r = s.plan.rooms.find((x) => x.id === id)
      if (!r) return
      const c = centroid(r.floorPolygon)
      // From a corner, a step in
      let at = c
      let far = 0
      for (const p of r.floorPolygon) {
        const q = { x: p.x + (c.x - p.x) * 0.28, y: p.y + (c.y - p.y) * 0.28 }
        const d = Math.hypot(q.x - c.x, q.y - c.y)
        if (d > far && pointInPolygon(q, r.floorPolygon)) {
          far = d
          at = q
        }
      }
      setInside(true)
      stage.current?.stand(at, at === c ? { x: c.x + 1, y: c.y } : c)
    }
    const only = room ?? (s.plan.rooms.length === 1 ? s.plan.rooms[0].id : null)
    if (only) return enter(only)
    openMenu(e, s.plan.rooms.map((r) => ({ label: r.name, icon: 'walk', action: () => enter(r.id) })))
  }
  const picture = () => {
    const url = stage.current?.picture()
    if (url) void fetch(url).then((r) => r.blob()).then((b) => saveFile(b, `${s.project.name} - ${tr('Lighting', 'الإضاءة')}.png`))
  }

  const working = circuits.lamps.filter((l) => !l.problem).length
  const dark = circuits.lamps.length - working
  const anyOn = circuits.lamps.some((l) => l.level > 0)
  const show = (p: Panel) => setPanel(panel === p && !wide ? null : p)
  const tool = (title: string, icon: string, on: boolean, act: (e: MouseEvent) => void, disabled = false) =>
    <button class={cls('toolbtn', on && 'on')} disabled={disabled} onClick={act as any}><Icon name={icon} size={21} /><span>{title}</span></button>

  return (
    <div class="work split">
      <div class="main">
        <div class="stage lit">
          <canvas ref={canvas} aria-label={tr('Realistic lighting', 'الإضاءة الواقعية')} />
          {failed && <div class="boot"><p>{tr('This browser can’t show 3D', 'هذا المتصفح لا يدعم العرض ثلاثي الأبعاد')}</p></div>}
          {!done && !failed && <div class="litprogress"><i style={{ width: `${Math.round(progress * 100)}%` }} /><span>{tr('Working out the light…', 'جارٍ حساب الإضاءة…')} {Math.round(progress * 100)}%</span></div>}
          <div class="floating tr">
            <IconButton icon="power" active={anyOn} label={anyOn ? tr('Turn all lamps off', 'إطفاء كل اللمبات') : tr('Turn all lamps on', 'تشغيل كل اللمبات')} onClick={() => all(!anyOn)} />
            <IconButton icon={inside ? 'cube' : 'walk'} active={inside} label={inside ? tr('Look from above', 'العرض من أعلى') : tr('Stand inside a room', 'الوقوف داخل غرفة')} onClick={walk} />
            <IconButton icon="image" label={tr('Save a picture', 'حفظ صورة')} onClick={picture} />
          </div>
          {map && <div class="luxlegend">{luxSteps.map(([lux, c]) => <span key={lux} dir="ltr"><i style={{ background: c }} />{lux}</span>)}<b>{tr('lux', 'لوكس')}</b></div>}
          {!circuits.lamps.length && done
            ? <div class="bubble wide">{tr('There are no lamps in this project yet.', 'لا توجد لمبات في هذا المشروع بعد.')} <button class="textbtn" onClick={openTrade}>{tr('Add lamps', 'إضافة لمبات')}</button></div>
            : dark > 0 && state.needsRuns && done && panel !== 'switches'
              ? <div class="bubble wide"><Icon name="warning" size={16} /> {tr(`${dark} lamps do not work: their runs are not laid properly.`, `${dark} لمبة لا تعمل: خطوطها غير ممدودة بطريقة صحيحة.`)} <button class="textbtn" onClick={() => setPanel('switches')}>{tr('Show', 'عرض')}</button></div>
              : done && !anyOn && day?.share === 0
                ? <div class="bubble wide">{tr('All lamps are off and it is night.', 'كل اللمبات مطفأة والوقت ليل.')} <button class="textbtn" onClick={() => all(true)}>{tr('Turn them on', 'تشغيل اللمبات')}</button></div>
              : inside && done && <div class="bubble">{tr('Drag to look around; tap the floor to walk; tap a switch to work it', 'اسحب للنظر حولك، واضغط على الأرضية للتحرك، وعلى المفتاح لتشغيله')}</div>}
        </div>
        <div class="timebar">
          <div class="chips">
            {choices().moments.map((m) => <button class={cls('chip', 'small', Math.abs(state.hour - m.value) < 0.01 && 'on')} key={m.id} onClick={() => setState({ hour: m.value })}>{m.title}</button>)}
          </div>
          <div class="hours" dir="ltr">
            <Icon name={(day?.share ?? 0) > 0 ? 'sun' : 'moon'} size={19} />
            <input type="range" class="dayrange" min={0} max={24} step={0.25} value={state.hour} aria-label={tr('Time of day', 'وقت اليوم')} onInput={(e) => setState({ hour: Number(e.currentTarget.value) })} />
            <b class="num" dir="auto">{hourText(state.hour)}</b>
          </div>
          <label class="hours">
            <span class="note">{tr('Daylight', 'إضاءة البيئة')}</span>
            <input type="range" dir="ltr" min={0} max={100} step={5} value={Math.round(state.daylight * 100)} onInput={(e) => setState({ daylight: Number(e.currentTarget.value) / 100 })} />
            <b class="num" dir="ltr">{Math.round((day?.share ?? 0) * 100)}%</b>
          </label>
        </div>
        <div class="toolbar bottom tools">
          {tool(tr('Switches', 'المفاتيح'), 'toggle', panel === 'switches', () => show('switches'))}
          {tool(tr('View', 'العرض'), 'eye', panel === 'view', () => show('view'))}
          {tool(tr('Light levels', 'شدة الإضاءة'), 'gauge', panel === 'report', () => show('report'))}
          {tool(tr('Lux map', 'خريطة اللوكس'), 'grid', map, () => setMap(!map))}
          {tool(tr('IES library', 'مكتبة IES'), 'library', false, () => openLibrary())}
        </div>
      </div>
      {panel === 'lamp' && lamp && s.design.items.some((i) => i.id === lamp)
        ? <div class="dock lampdock" key={lamp}><LampPanel s={s} id={lamp} close={() => setPanel(wide ? 'switches' : null)} /></div>
        : panel === 'switches' ? <SwitchesPanel s={s} circuits={circuits} state={state} room={room} set={setState} flip={flip} all={all} openTrade={openTrade}
          openLamp={(id) => { setLamp(id); setPanel('lamp') }} close={wide ? undefined : () => setPanel(null)} />
          : panel === 'view' ? (
            <div class="dock">
              <div class="head"><Icon name="eye" /><div class="t"><b>{tr('View', 'العرض')}</b></div>{!wide && <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={() => setPanel(null)} />}</div>
              <Section>
                <Slider label={tr('Exposure', 'سطوع الصورة')} value={view.gain} text={`${Math.round(view.gain * 100)}%`} min={0.3} max={2.5} step={0.05} onChange={(gain) => setView({ gain })} />
                <Toggle label={tr('Ceilings', 'السقف')} value={view.ceiling} onChange={(ceiling) => setView({ ceiling })} />
                <Toggle label={tr('Glow around lamps', 'وهج حول اللمبات')} value={view.halo} onChange={(halo) => setView({ halo })} />
                <Toggle label={tr('Beams of light', 'مخاريط الضوء')} value={view.cones} onChange={(cones) => setView({ cones })} />
                <Toggle label={tr('Lux map', 'خريطة شدة الإضاءة (لوكس)')} value={map} onChange={setMap} />
              </Section>
              <Section footer={tr('When off, every lamp lights even with no runs, to try the design first.', 'عند إيقافه تضيء كل اللمبات حتى بدون تمديدات، لتجربة التصميم أولًا.')}>
                <Toggle label={tr('Lamps need their runs laid', 'اللمبات تعمل فقط مع تمديدات صحيحة')} value={state.needsRuns} onChange={(needsRuns) => setState({ needsRuns })} />
              </Section>
            </div>
          ) : panel === 'report' && <ReportPanel rooms={report} close={wide ? undefined : () => setPanel(null)} />}
    </div>
  )
}

// MARK: - Panels

function SwitchesPanel({ s, circuits, state, room, set, flip, all, openLamp, openTrade, close }: {
  s: Session; circuits: Circuits; state: LightState; room: string | null; set: (part: Partial<LightState>) => void; flip: (id: string, gang: number) => void
  all: (on: boolean) => void; openLamp: (id: string) => void; openTrade: () => void; close?: () => void
}) {
  const item = (id: string) => s.design.items.find((i) => i.id === id)
  const dark = circuits.lamps.filter((l) => l.problem)
  const on = circuits.lamps.filter((l) => l.level > 0)
  const watts = on.reduce((t, l) => t + l.spec.watts * l.level * l.spec.level, 0)
  const rooms: { id: string | null; name: string }[] = [
    ...s.plan.rooms.filter((r) => !room || r.id === room).map((r) => ({ id: r.id as string | null, name: r.name })),
    ...(room ? [] : [{ id: null, name: tr('Elsewhere', 'أماكن أخرى') }]),
  ]
  const known = new Set(s.plan.rooms.map((r) => r.id))
  const inRoom = (i: Item | undefined, id: string | null) => !!i && (id === null ? !i.roomId || !known.has(i.roomId) : i.roomId === id)
  const reasons = [...new Set(dark.map((l) => l.title ?? ''))]

  const lampChip = (id: string) => {
    const l = circuits.lamps.find((x) => x.id === id), i = item(id)
    if (!l || !i) return null
    return (
      <button class={cls('lampchip', l.level > 0 && 'lit')} key={id} style={{ '--lamp': l.spec.color ?? whiteOf(l.spec.kelvin) }} title={itemType(i.typeId).title} onClick={() => openLamp(id)}>
        <Icon name={l.problem ? 'lightOff' : 'light'} size={15} /><span dir="ltr">{i.code}</span>
      </button>
    )
  }
  const switchCard = (w: SwitchNow) => {
    const i = item(w.id)!
    const buttons = w.gangs.length
    return (
      <div class="switchcard" key={w.id}>
        <div class="head">
          <SymbolIcon type={i.typeId} size={32} color={itemColor(i)} />
          <div class="t"><b>{itemType(i.typeId).title}</b><small><span dir="ltr">{i.code}</span>{w.partners.length > 0 && ` · ${tr('with', 'مع')} ${w.partners.map((p) => item(p)?.code).join('، ')}`}</small></div>
        </div>
        {w.problem && state.needsRuns && <p class="lightwarn"><Icon name="warning" size={15} /><span>{w.title}</span></p>}
        {w.gangs.map((lamps, g) => {
          const key = keyOf(w.id, g)
          const lit = lamps.some((id) => (circuits.lamps.find((l) => l.id === id)?.level ?? 0) > 0)
          const blocked = !!w.problem && state.needsRuns
          const shownOn = w.partners.length && !blocked ? lit : !state.off.includes(key)
          return (
            <div key={g}>
              <label class={cls('gang', (blocked || !lamps.length) && 'faint')}>
                <span class="rowlabel">{buttons > 1 ? tr(`Button ${g + 1}`, `الزر ${g + 1}`) : tr('Lamps', 'اللمبات')}</span>
                <span class="lampchips">{lamps.length ? lamps.map(lampChip) : <small class="secondary">{tr('no lamps', 'بدون لمبات')}</small>}</span>
                <input type="checkbox" class="switch" checked={shownOn} onChange={() => flip(w.id, g)} />
              </label>
              {i.typeId === 'el.swdim' && <Slider label={tr('Dimmer', 'الديمر')} value={Math.round((state.levels[key] ?? 1) * 100)} text={`${Math.round((state.levels[key] ?? 1) * 100)}%`} min={5} max={100} step={5} onChange={(v) => set({ levels: { ...state.levels, [key]: v / 100 } })} />}
            </div>
          )
        })}
      </div>
    )
  }
  return (
    <div class="dock lightdock">
      <div class="head">
        <Icon name="toggle" />
        <div class="t"><b>{tr('Switches and lamps', 'المفاتيح واللمبات')}</b><small>{tr(`${on.length} of ${circuits.lamps.length} lamps on · ${Math.round(watts)} W`, `${on.length} من ${circuits.lamps.length} لمبة مضاءة · ${Math.round(watts)} واط`)}</small></div>
        {close && <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />}
      </div>
      <div class="actions">
        <button class="btn small" onClick={() => all(true)}><Icon name="light" size={17} />{tr('All on', 'تشغيل الكل')}</button>
        <button class="btn small" onClick={() => all(false)}><Icon name="lightOff" size={17} />{tr('All off', 'إطفاء الكل')}</button>
      </div>
      {dark.length > 0 && state.needsRuns && (
        <div class="lightalert">
          <b><Icon name="warning" size={17} />{tr(`${dark.length} lamps do not work`, `${dark.length} لمبة لا تعمل`)}</b>
          {reasons.map((r) => <p key={r}>{r} <small>({dark.filter((l) => l.title === r).map((l) => item(l.id)?.code).join('، ')})</small></p>)}
          <p class="note">{dark[0].fix}</p>
          <div class="hrow"><button class="btn primary small" onClick={() => layRuns(s, 'electrical')}><Icon name="route" size={17} />{tr('Lay the runs', 'مدّ الخطوط تلقائيًا')}</button><button class="btn small" onClick={openTrade}>{tr('Electrical', 'الكهرباء')}</button></div>
        </div>
      )}
      {rooms.map((r) => {
        const switches = circuits.switches.filter((w) => inRoom(item(w.id), r.id))
        const worked = new Set(circuits.switches.flatMap((w) => w.gangs.flat()))
        const loose = circuits.lamps.filter((l) => !worked.has(l.id) && inRoom(item(l.id), r.id))
        if (!switches.length && !loose.length) return null
        return (
          <section class="lightroom" key={r.id ?? '-'}>
            <h2>{r.name}</h2>
            {switches.map(switchCard)}
            {loose.length > 0 && <div class="switchcard"><div class="gang faint"><span class="rowlabel">{tr('Lamps with no switch', 'لمبات بدون مفتاح')}</span><span class="lampchips">{loose.map((l) => lampChip(l.id))}</span></div></div>}
          </section>
        )
      })}
      {!circuits.lamps.length && !circuits.switches.length && (
        <div class="empty"><Icon name="lamp" size={40} stroke={1.5} /><b>{tr('No lamps yet', 'لا توجد لمبات بعد')}</b><p>{tr('Place lamps, switches and a distribution board from the electrical trade, then lay the runs.', 'ضع اللمبات والمفاتيح ولوحة التوزيع من تخصص الكهرباء ثم مدّ الخطوط.')}</p><button class="btn primary" onClick={openTrade}><Icon name="zap" size={18} />{tr('Electrical', 'الكهرباء')}</button></div>
      )}
    </div>
  )
}

const verdicts = { low: [tr('Not enough', 'غير كافية'), 'var(--orange)'], good: [tr('Good', 'مناسبة'), 'var(--green)'], high: [tr('More than needed', 'أكثر من المطلوب'), 'var(--tint)'] } as const

function ReportPanel({ rooms, close }: { rooms: RoomLight[] | null; close?: () => void }) {
  const watts = rooms?.reduce((t, r) => t + r.watts, 0) ?? 0, lumens = rooms?.reduce((t, r) => t + r.lumens, 0) ?? 0
  return (
    <div class="dock">
      <div class="head">
        <Icon name="gauge" />
        <div class="t"><b>{tr('Light in each room', 'شدة الإضاءة في كل غرفة')}</b><small>{tr(`All lamps: ${Math.round(watts)} W · ${Math.round(lumens)} lm`, `كل اللمبات: ${Math.round(watts)} واط · ${Math.round(lumens)} لومن`)}</small></div>
        {close && <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />}
      </div>
      {!rooms ? <div class="empty"><span class="spinner" /><p>{tr('Working out the light…', 'جارٍ حساب الإضاءة…')}</p></div> : rooms.map((r) => {
        const [title, color] = verdicts[r.verdict]
        const share = Math.min(1, r.average / Math.max(r.wanted * 1.6, 1))
        return (
          <div class="luxcard" key={r.id}>
            <div class="top"><b>{r.name}</b><span style={{ color }}>{r.lamps ? title : tr('No lamps', 'بدون لمبات')}</span></div>
            <div class="luxbar" dir="ltr"><i style={{ width: `${share * 100}%`, background: color }} /><u style={{ left: `${100 / 1.6}%` }} /></div>
            <dl>
              <div><dt>{tr('Average', 'المتوسط')}</dt><dd>{Math.round(r.average)} {tr('lux', 'لوكس')}</dd></div>
              <div><dt>{tr('Wanted', 'المطلوب')}</dt><dd>{Math.round(r.wanted)} {tr('lux', 'لوكس')}</dd></div>
              <div><dt>{tr('Lowest – highest', 'الأقل – الأعلى')}</dt><dd dir="ltr">{Math.round(r.lowest)} – {Math.round(r.highest)}</dd></div>
              <div><dt>{tr('Now', 'الآن')}</dt><dd>{Math.round(r.now)} {tr('lux', 'لوكس')}</dd></div>
              <div><dt>{tr('Lamps working', 'لمبات تعمل')}</dt><dd>{tr(`${r.working} of ${r.lamps}`, `${r.working} من ${r.lamps}`)}</dd></div>
              <div><dt>{tr('Load', 'الحمل')}</dt><dd>{Math.round(r.watts)} {tr('W', 'واط')} · {r.wattsPerMetre.toFixed(1)} {tr('W/m²', 'واط/م²')}</dd></div>
            </dl>
          </div>
        )
      })}
      <p class="note">{tr('With every working lamp on, 80 cm above the floor, with no daylight.', 'عند تشغيل كل اللمبات العاملة، على ارتفاع 80 سم من الأرض، وبدون ضوء النهار.')}</p>
    </div>
  )
}

export { openLamp }
