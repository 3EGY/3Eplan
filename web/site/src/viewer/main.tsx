// The project viewer: one HTML file, to look at only. The plan by its layers, and the model lit by its lamps, worked by
// its switches at the times of day. Built on its own (vite.viewer.config.ts) and written into the file by the export.
import { render } from 'preact'
import { useEffect, useMemo, useRef, useState } from 'preact/hooks'
import type { LampLook, SwitchDot } from '../lightscene'
import { LightStage, luxSteps } from '../lightscene'
import type { Plan } from '../model'
import { centroid, pointInPolygon } from '../model'
import { owner, toPlan } from '../stage3d'
import type { Lamp, Meta, Pack, Switch } from './light'
import { keyOf, Light, unpack } from './light'
import { PlanView } from './plan'
import css from './viewer.css?inline'

let arabic = document.documentElement.lang === 'ar'
const t = (en: string, ar: string) => (arabic ? ar : en)

type Tab = '2d' | '3d'
type Side = 'switches' | 'layers' | 'view'
type Card = { lamp: Lamp } | { sw: Switch } | { note: string } | null

interface Look { gain: number; ceiling: boolean; halo: boolean; cones: boolean; map: boolean }

function Viewer({ pack, glb }: { pack: Pack; glb: Uint8Array }) {
  const meta = pack.meta
  const light = useMemo(() => new Light(meta, pack), [])
  const plan = useMemo(() => ({ rooms: meta.rooms, walls: meta.walls }) as unknown as Plan, [])
  const wide = matchMedia('(min-width: 780px)').matches
  const [tab, setTab] = useState<Tab>('3d')
  const [side, setSide] = useState<Side>('switches')
  const [open, setOpen] = useState(wide)
  const [off, setOff] = useState(() => new Set(meta.state.off))
  const [dims, setDims] = useState<Record<string, number>>(meta.state.levels ?? {})
  const [moment, setMoment] = useState(meta.moments.find((m) => m.id === meta.state.moment) ?? meta.moments[meta.moments.length - 1])
  const [hidden, setHidden] = useState(() => new Set<string>())
  const [look, setLook] = useState<Look>({ gain: 1, ceiling: false, halo: true, cones: false, map: false })
  const [card, setCard] = useState<Card>(null)
  const [inside, setInside] = useState<string | null>(null)
  const [failed, setFailed] = useState(false)
  const [ready, setReady] = useState(false)
  const needsRuns = meta.state.needsRuns

  const levels = useMemo(() => light.levels({ off, levels: dims, needsRuns }), [off, dims])
  const lit = useMemo(() => new Set(meta.lamps.filter((_, i) => levels[i] > 0).map((l) => l.id)), [levels])
  const switchOn = useMemo(() => new Map(meta.switches.map((w) => [w.id, w.gangs.some((g) => g.some((id) => lit.has(id)))])), [lit])

  // MARK: Switches

  const flip = (id: string, gang: number) => {
    const key = keyOf(id, gang), next = new Set(off)
    if (next.has(key)) next.delete(key)
    else next.add(key)
    setOff(next)
  }
  const all = (on: boolean) => {
    const next = new Set<string>()
    if (!on) {
      const seen = new Set<string>()
      for (const w of meta.switches) {
        // One end of a two-way pair is enough
        if (w.partners.some((p) => seen.has(p))) continue
        seen.add(w.id)
        w.gangs.forEach((_, g) => next.add(keyOf(w.id, g)))
      }
    }
    setOff(next)
  }
  const anyOn = lit.size > 0
  const gangOn = (w: Switch, g: number) => w.gangs[g].some((id) => lit.has(id))
  const blocked = (w: Switch) => !!w.problem && needsRuns
  const tapSwitch = (w: Switch, gang?: number) => {
    if (blocked(w)) return setCard({ note: `${w.code} · ${w.title}\n${w.problem}` })
    if (gang === undefined && w.gangs.length > 1) return setCard({ sw: w })
    flip(w.id, gang ?? 0)
  }

  // MARK: The 3D view

  const canvas = useRef<HTMLCanvasElement>(null)
  const stage = useRef<LightStage | null>(null)
  const tap = useRef<(hits: import('three').Intersection[]) => void>(() => {})
  tap.current = (hits) => {
    const st = stage.current
    for (const h of hits) {
      const d = owner(h.object)
      if (!d || (d.type === 'ceiling' && !h.object.visible)) continue
      if (d.type === 'trade element') {
        const w = meta.switches.find((x) => x.id === d.id)
        if (w) {
          let gang = 0
          if (w.gangs.length > 1) {
            // The button under the finger
            const n = { x: -w.outward.x, y: -w.outward.y }, at = toPlan(h.point), p = { x: at.x - w.at.x, y: at.y - w.at.y }
            gang = Math.min(w.gangs.length - 1, Math.max(0, Math.floor(((p.x * n.y - p.y * n.x) / Math.max(w.width, 0.05) + 0.5) * w.gangs.length)))
          }
          return tapSwitch(w, gang)
        }
        const l = meta.lamps.find((x) => x.id === d.id)
        if (l) return setCard({ lamp: l })
      }
      if (st?.inside && d.type === 'floor') return st.stand(toPlan(h.point))
      if (d.type !== 'trade element') break
    }
    setCard(null)
  }

  useEffect(() => {
    let st: LightStage
    try {
      st = new LightStage(canvas.current!)
    } catch (e) {
      console.warn(e)
      setFailed(true)
      setTab('2d')
      return
    }
    stage.current = st
    st.onTap = (hits) => tap.current(hits)
    let gone = false
    void st.load(glb, new Map(Object.entries(meta.finishes)), plan).then(() => {
      if (!gone) setReady(true)
    }).catch((e) => {
      console.warn(e)
      setFailed(true)
      setTab('2d')
    })
    return () => {
      gone = true
      stage.current = null
      st.dispose()
    }
  }, [])

  useEffect(() => {
    const st = stage.current
    if (!st || !ready) return
    const looks: LampLook[] = meta.lamps.map((l, i) => ({ id: l.id, level: levels[i], color: l.color, lumens: l.lumens, beam: l.beam, shape: l.shape }))
    const dots: SwitchDot[] = meta.switches.map((w) => ({
      id: w.id, at: { x: w.at.x - w.outward.x * 0.03, y: w.at.y - w.outward.y * 0.03, z: w.at.z }, on: switchOn.get(w.id) ?? false,
    }))
    st.setLamps(looks, meta.beams, dots, { halo: look.halo, cones: look.cones })
    st.setLight(light.colors(levels, moment))
    st.setSky(moment.background)
  }, [ready, levels, moment, look.halo, look.cones])
  useEffect(() => stage.current?.setGain(look.gain), [ready, look.gain])
  useEffect(() => stage.current?.showCeilings(look.ceiling), [ready, look.ceiling])
  useEffect(() => {
    const st = stage.current
    if (!st || !ready) return
    st.showMap(look.map)
    st.setSky(moment.background)
  }, [ready, look.map])
  useEffect(() => stage.current?.hideLayers(hidden), [ready, hidden])

  const enter = (id: string) => {
    const r = meta.rooms.find((x) => x.id === id)
    const st = stage.current
    if (!r || !st || r.floorPolygon.length < 3) return
    const c = centroid(r.floorPolygon)
    // From a corner, a step in
    let at = c, far = 0
    for (const p of r.floorPolygon) {
      const q = { x: p.x + (c.x - p.x) * 0.28, y: p.y + (c.y - p.y) * 0.28 }
      const d = Math.hypot(q.x - c.x, q.y - c.y)
      if (d > far && pointInPolygon(q, r.floorPolygon)) {
        far = d
        at = q
      }
    }
    setTab('3d')
    setInside(id)
    st.stand(at, at === c ? { x: c.x + 1, y: c.y } : c)
    if (!wide) setOpen(false)
  }
  const overview = () => {
    setInside(null)
    stage.current?.overview(plan)
  }
  const picture = () => {
    const url = stage.current?.picture()
    if (!url) return
    const a = document.createElement('a')
    a.href = url
    a.download = `${meta.name} - ${t('Lighting', 'الإضاءة')}.png`
    a.click()
  }

  // MARK: The plan

  const planHost = useRef<HTMLDivElement>(null)
  const planView = useRef<PlanView | null>(null)
  useEffect(() => {
    const v = new PlanView(planHost.current!, pack.text('svg'), meta)
    planView.current = v
    v.onSwitch = (w) => tapSwitch(w)
    v.onLamp = (l) => setCard({ lamp: l })
    v.onEmpty = () => setCard(null)
    return () => v.dispose()
  }, [])
  useEffect(() => {
    const v = planView.current
    if (!v) return
    v.onSwitch = (w) => tapSwitch(w)
    v.show({ hidden, levels, share: moment.share, switchOn })
  })

  // MARK: The page

  const sections = useMemo(() => {
    const out = new Map<string, typeof meta.layers>()
    for (const l of meta.layers) out.set(l.section, [...(out.get(l.section) ?? []), l])
    return [...out]
  }, [])
  const byRoom = useMemo(() => {
    const out = new Map<string, Switch[]>()
    for (const w of meta.switches) {
      const k = w.room ?? t('Other', 'أخرى')
      out.set(k, [...(out.get(k) ?? []), w])
    }
    return [...out]
  }, [])
  const dark = meta.lamps.filter((l) => l.problem).length
  const free = meta.lamps.filter((l) => !l.switches.length).length
  const codeOf = (id: string) => meta.switches.find((x) => x.id === id)?.code ?? ''
  const toggleLayers = (ids: string[], show: boolean) => {
    const next = new Set(hidden)
    for (const id of ids) {
      if (show) next.delete(id)
      else next.add(id)
    }
    setHidden(next)
  }

  const gangButton = (w: Switch, g: number) => {
    const lamps = w.gangs[g].length, on = gangOn(w, g)
    return (
      <button class={'gang' + (on ? ' on' : '')} disabled={!lamps || blocked(w)} onClick={() => tapSwitch(w, g)}
        title={w.gangs[g].map((id) => meta.lamps.find((l) => l.id === id)?.code ?? '').join('، ')}>
        <i />
        <span>{w.gangs.length > 1 ? t(`Button ${g + 1}`, `زر ${g + 1}`) : on ? t('On', 'يعمل') : t('Off', 'مطفأ')}</span>
        <small>{lamps ? t(`${lamps} lamp${lamps > 1 ? 's' : ''}`, lamps === 1 ? 'لمبة واحدة' : lamps === 2 ? 'لمبتان' : `${lamps} لمبات`) : t('No lamps', 'بدون لمبات')}</small>
      </button>
    )
  }

  const switches = (
    <div class="list">
      <div class="row2">
        <button class="btn" onClick={() => all(true)}>{t('All on', 'تشغيل الكل')}</button>
        <button class="btn" onClick={() => all(false)}>{t('All off', 'إطفاء الكل')}</button>
      </div>
      {dark > 0 && needsRuns && <p class="hint warn">{t(`${dark} lamps are not wired yet and stay dark.`, `${dark} لمبة غير موصّلة بعد، فلا تضيء.`)}</p>}
      {free > 0 && <p class="hint">{t(`${free} lamps have no switch.`, `${free} لمبة بدون مفتاح.`)}</p>}
      {!meta.switches.length && <p class="hint">{t('This project has no light switches.', 'لا توجد مفاتيح إضاءة في هذا المشروع.')}</p>}
      {byRoom.map(([room, list]) => (
        <section key={room}>
          <h4>{room}</h4>
          {list.map((w) => (
            <div class="sw" key={w.id}>
              <div class="swhead"><b dir="ltr">{w.code}</b><span>{w.title}</span></div>
              {w.partners.length > 0 && <small class="muted">{t('Also worked from ', 'يعمل أيضًا من ')}<span dir="ltr">{w.partners.map(codeOf).join(', ')}</span></small>}
              {blocked(w) && <small class="warn">{w.problem}</small>}
              <div class="gangs">{w.gangs.map((_, g) => gangButton(w, g))}</div>
              {w.dimmer && w.gangs.map((_, g) => (
                <label class="dim" key={g}>
                  <span>{t('Dimmer', 'التعتيم')}{w.gangs.length > 1 ? ` ${g + 1}` : ''}</span>
                  <input type="range" min={5} max={100} value={Math.round((dims[keyOf(w.id, g)] ?? 1) * 100)}
                    onInput={(e) => setDims({ ...dims, [keyOf(w.id, g)]: Number((e.target as HTMLInputElement).value) / 100 })} />
                </label>
              ))}
            </div>
          ))}
        </section>
      ))}
    </div>
  )

  const layers = (
    <div class="list">
      <div class="row2">
        <button class="btn" onClick={() => setHidden(new Set())}>{t('Show all', 'إظهار الكل')}</button>
        <button class="btn" onClick={() => setHidden(new Set(meta.layers.map((l) => l.id)))}>{t('Hide all', 'إخفاء الكل')}</button>
      </div>
      {sections.map(([section, list]) => {
        const shown = list.filter((l) => !hidden.has(l.id)).length
        return (
          <section key={section}>
            <label class="lhead">
              <input type="checkbox" checked={shown > 0} ref={(e) => { if (e) e.indeterminate = shown > 0 && shown < list.length }}
                onChange={() => toggleLayers(list.map((l) => l.id), shown === 0)} />
              <h4>{section}</h4>
            </label>
            {list.map((l) => (
              <label class="layer" key={l.id}>
                <input type="checkbox" checked={!hidden.has(l.id)} onChange={() => toggleLayers([l.id], hidden.has(l.id))} />
                <i style={{ background: l.color }} />
                <span>{l.title}</span>
                <small dir="ltr">{l.id}</small>
              </label>
            ))}
          </section>
        )
      })}
    </div>
  )

  const toggle = (key: keyof Look, title: string) => (
    <label class="toggle">
      <span>{title}</span>
      <input type="checkbox" checked={!!look[key]} onChange={() => setLook({ ...look, [key]: !look[key] })} />
    </label>
  )
  const view = (
    <div class="list">
      {!failed && (
        <>
          <section>
            <h4>{t('Model', 'المجسم')}</h4>
            <label class="dim">
              <span>{t('Brightness', 'السطوع')}</span>
              <input type="range" min={30} max={300} value={Math.round(look.gain * 100)} onInput={(e) => setLook({ ...look, gain: Number((e.target as HTMLInputElement).value) / 100 })} />
            </label>
            {toggle('ceiling', t('Ceilings', 'الأسقف'))}
            {toggle('halo', t('Lamp glow', 'توهّج اللمبات'))}
            {toggle('cones', t('Light beams', 'أشعة الضوء'))}
            {toggle('map', t('Light level map (lux)', 'خريطة شدة الإضاءة (لوكس)'))}
            {look.map && (
              <div class="legend">{luxSteps.map(([lux, c]) => <span key={lux}><i style={{ background: c }} />{lux}</span>)}</div>
            )}
          </section>
          <section>
            <h4>{t('Stand inside a room', 'الوقوف داخل غرفة')}</h4>
            <div class="rooms">
              {meta.rooms.map((r) => <button key={r.id} class={'chip' + (inside === r.id ? ' on' : '')} onClick={() => enter(r.id)}>{r.name}</button>)}
            </div>
            <div class="row2">
              <button class="btn" onClick={() => { setTab('3d'); overview() }}>{t('Look from above', 'العرض من أعلى')}</button>
              <button class="btn" onClick={() => { setTab('3d'); setTimeout(picture, 60) }}>{t('Save a picture', 'حفظ صورة')}</button>
            </div>
          </section>
        </>
      )}
      <section class="about">
        <h4>{t('About this file', 'عن هذا الملف')}</h4>
        <p>{meta.created}</p>
        <p>{meta.exported}</p>
        <p class="muted">{t('Made with ', 'صُنع بواسطة ')}<span dir="ltr">{meta.app}</span>. {t('For viewing only: changes are not saved.', 'للعرض فقط: التغييرات لا تُحفظ.')}</p>
      </section>
    </div>
  )

  return (
    <div class={'app' + (open ? ' open' : '')}>
      <header>
        <div class="brand">
          <span class="mark">3E</span>
          <div><b>{meta.name}</b><small>{t('Project viewer', 'ملف عرض المشروع')}</small></div>
        </div>
        <div class="tabs">
          <button class={tab === '2d' ? 'on' : ''} onClick={() => setTab('2d')}>{t('Plan 2D', 'المخطط 2D')}</button>
          <button class={tab === '3d' ? 'on' : ''} disabled={failed} onClick={() => setTab('3d')}>{t('Model 3D', 'المجسم 3D')}</button>
        </div>
        <div class="acts">
          <button class={'round' + (anyOn ? ' lit' : '')} title={anyOn ? t('Turn all lamps off', 'إطفاء كل اللمبات') : t('Turn all lamps on', 'تشغيل كل اللمبات')} onClick={() => all(!anyOn)}>
            <svg viewBox="0 0 24 24"><path d="M12 3v8M6.3 6.8a8 8 0 1 0 11.4 0" /></svg>
          </button>
          <button class={'round' + (open ? ' on' : '')} title={t('Panel', 'اللوحة')} onClick={() => setOpen(!open)}>
            <svg viewBox="0 0 24 24"><path d="M4 6h16M4 12h16M4 18h16" /></svg>
          </button>
        </div>
      </header>
      <main>
        <section class="stage">
          <div class={'pane plan2d' + (tab === '2d' ? ' shown' : '')} ref={planHost} />
          <div class={'pane model3d' + (tab === '3d' ? ' shown' : '')}>
            <canvas ref={canvas} />
            {!ready && !failed && <div class="wait">{t('Preparing the model…', 'جارٍ تجهيز المجسم…')}</div>}
          </div>
          {failed && tab === '3d' && <div class="wait">{t('This browser can’t show 3D', 'هذا المتصفح لا يدعم العرض ثلاثي الأبعاد')}</div>}
          <div class="floating">
            {tab === '2d' && (
              <>
                <button class="round" title={t('Zoom in', 'تكبير')} onClick={() => planView.current?.zoomBy(1.4)}><svg viewBox="0 0 24 24"><path d="M12 5v14M5 12h14" /></svg></button>
                <button class="round" title={t('Zoom out', 'تصغير')} onClick={() => planView.current?.zoomBy(1 / 1.4)}><svg viewBox="0 0 24 24"><path d="M5 12h14" /></svg></button>
                <button class="round" title={t('Whole plan', 'المخطط كاملًا')} onClick={() => planView.current?.fit()}><svg viewBox="0 0 24 24"><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5" /></svg></button>
              </>
            )}
            {tab === '3d' && inside && <button class="chip on" onClick={overview}>{t('Look from above', 'العرض من أعلى')}</button>}
          </div>
          <div class="times">
            {meta.moments.map((m) => <button key={m.id} class={m.id === moment.id ? 'on' : ''} onClick={() => setMoment(m)}>{m.title}</button>)}
          </div>
          {card && <CardView card={card} levels={levels} meta={meta} close={() => setCard(null)} gang={(w, g) => tapSwitch(w, g)} gangOn={gangOn} />}
        </section>
        <aside>
          <nav>
            <button class={side === 'switches' ? 'on' : ''} onClick={() => setSide('switches')}>{t('Switches', 'المفاتيح')}</button>
            <button class={side === 'layers' ? 'on' : ''} onClick={() => setSide('layers')}>{t('Layers', 'الطبقات')}</button>
            <button class={side === 'view' ? 'on' : ''} onClick={() => setSide('view')}>{t('View', 'العرض')}</button>
          </nav>
          <div class="scroll">{side === 'switches' ? switches : side === 'layers' ? layers : view}</div>
        </aside>
      </main>
    </div>
  )
}

function CardView({ card, levels, meta, close, gang, gangOn }: {
  card: NonNullable<Card>; levels: number[]; meta: Meta; close: () => void; gang: (w: Switch, g: number) => void; gangOn: (w: Switch, g: number) => boolean
}) {
  let body
  if ('lamp' in card) {
    const l = card.lamp, i = meta.lamps.indexOf(l), level = levels[i] ?? 0
    const from = l.switches.map((id) => meta.switches.find((w) => w.id === id)?.code).filter(Boolean).join('، ')
    body = (
      <>
        <div class="swhead"><i class="swatch" style={{ background: l.color }} /><b dir="ltr">{l.code}</b><span>{l.title}</span></div>
        <p>{l.room ? l.room + ' · ' : ''}{Math.round(l.lumens)} {t('lm', 'لومن')} · {Math.round(l.watts)} {t('W', 'واط')} · {Math.round(l.kelvin)}K</p>
        <p class={level > 0 ? 'good' : 'muted'}>{level > 0 ? t(`On ${Math.round(level * 100)}%`, `تعمل ${Math.round(level * 100)}%`) : t('Off', 'مطفأة')}{from ? ' · ' + t('switch ', 'المفتاح ') + from : ''}</p>
        {l.problem && <p class="warn">{l.problem}</p>}
      </>
    )
  } else if ('sw' in card) {
    const w = card.sw
    body = (
      <>
        <div class="swhead"><b dir="ltr">{w.code}</b><span>{w.title}</span></div>
        <div class="gangs">
          {w.gangs.map((g, k) => (
            <button key={k} class={'gang' + (gangOn(w, k) ? ' on' : '')} disabled={!g.length} onClick={() => gang(w, k)}>
              <i /><span>{t(`Button ${k + 1}`, `زر ${k + 1}`)}</span>
              <small dir="ltr">{g.map((id) => meta.lamps.find((x) => x.id === id)?.code).filter(Boolean).join(', ') || '—'}</small>
            </button>
          ))}
        </div>
      </>
    )
  } else {
    body = <p class="pre">{card.note}</p>
  }
  return (
    <div class="card">
      <button class="x" onClick={close} aria-label={t('Close', 'إغلاق')}>×</button>
      {body}
    </div>
  )
}

async function start() {
  const style = document.createElement('style')
  style.textContent = css
  document.head.appendChild(style)
  const boot = document.getElementById('e3boot')
  try {
    const pack = await unpack()
    arabic = pack.meta.lang === 'ar'
    document.documentElement.lang = pack.meta.lang
    document.documentElement.dir = arabic ? 'rtl' : 'ltr'
    const host = document.createElement('div')
    host.id = 'e3viewer'
    document.body.appendChild(host)
    boot?.remove()
    render(<Viewer pack={pack} glb={pack.bytes('glb')} />, host)
  } catch (e) {
    console.error(e)
    if (boot) boot.textContent = t('This file could not be opened in this browser. Try a recent Chrome, Safari, Edge or Firefox.', 'تعذّر فتح هذا الملف في هذا المتصفح. جرّب إصدارًا حديثًا من Chrome أو Safari أو Edge أو Firefox.')
  }
}

void start()
