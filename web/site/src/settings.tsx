// Settings: building, and per trade the heights, rules, runs and look (as the app's TradeSettingsView)
import { useEffect, useRef, useState } from 'preact/hooks'
import { call, callBytes, catalog, groupsOf, itemsIn, itemType, tradeInfo } from './core'
import { cm, isArabic, meters, setLanguage, tr, unit } from './i18n'
import { kindIcon } from './icons'
import type { Conductor, Named, Project, Settings, Trade, Vec3 } from './model'
import { SymbolIcon } from './shapes'
import { session, settings, setSettings } from './state'
import { TradeBar } from './takeoff'
import { ask, CmRow, forwardIcon, Icon, openMenu, openSheet, Row, Section, Segmented, Select, Sheet, StepRow, Toggle } from './ui'
import { wireText } from './wires'

export const openTradeSettings = (trade: string) => openSheet((close) => <SettingsSheet close={close} initial={trade} />)

type Electrical = Settings['electrical']

export function SettingsSheet({ close, initial = 'electrical' }: { close: () => void; initial?: string }) {
  const s = settings.value
  const [trade, setTrade] = useState(initial)
  const reset = async () => {
    const i = await ask(tr('Restore all default heights and rules?', 'استعادة كل الارتفاعات والقواعد الافتراضية؟'), '',
      [{ label: tr('Restore', 'استعادة'), danger: true }, { label: tr('Cancel', 'إلغاء'), cancel: true }])
    if (i === 0) {
      const standard = call<Settings>('settings.standard')
      setSettings((x) => Object.assign(x, standard))
    }
  }
  return (
    <Sheet title={tr('Settings', 'الإعدادات')} close={close} wide tall left={<span />} right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      <Section title={tr('Language', 'اللغة')}>
        <div class="pad"><Segmented value={isArabic ? 'ar' : 'en'} onChange={(l) => { if ((l === 'ar') !== isArabic) void saveAndSwitch(l) }} options={[['ar', 'العربية'], ['en', 'English']]} /></div>
      </Section>
      <Section title={tr('Building', 'المباني')} footer={tr("Walls linked to these values change with them. In a wall's tools, untick the link to give that wall its own thickness or height. Scanned walls keep their measured height until you link them.", 'الحوائط المرتبطة بهذه القيم تتغير معها. من أدوات الحائط، أزل علامة الارتباط ليأخذ الحائط سُمكه أو ارتفاعه الخاص. الحوائط الممسوحة تحتفظ بارتفاعها المقاس حتى تربطها.')}>
        <CmRow label={tr('Wall thickness', 'سُمك الحائط')} value={s.building.wallThickness} min={0.05} max={0.6} step={0.01} onChange={(v) => setSettings((x) => { x.building.wallThickness = v })} />
        <CmRow label={tr('Wall height', 'ارتفاع الحائط')} value={s.building.wallHeight} min={2} max={8} onChange={(v) => setSettings((x) => { x.building.wallHeight = v })} />
      </Section>
      <div style={{ marginBottom: '16px' }}><TradeBar value={trade} onChange={setTrade} counts={{}} /></div>
      {trade === 'electrical' && <ElectricalSettings s={s} />}
      {trade === 'plumbing' && <>
        <Section title={tr('Pipes', 'المواسير')}>
          <CmRow label={tr('Pipe level above floor', 'منسوب المواسير فوق الأرض')} value={s.plumbing.pipeElevation} min={0} max={3} onChange={(v) => setSettings((x) => { x.plumbing.pipeElevation = v })} />
          <StepRow label={tr('Default pipe diameter', 'قطر الماسورة الافتراضي')} value={s.plumbing.defaultPipeDiameter} text={`${s.plumbing.defaultPipeDiameter} ${unit.mm}`} min={10} max={160} step={5} onChange={(v) => setSettings((x) => { x.plumbing.defaultPipeDiameter = v })} />
        </Section>
        <Heights trade="plumbing" />
        <Limits s={s} />
      </>}
      {trade === 'finishes' && (
        <Section title={tr('Quantities', 'حساب الكميات')}>
          <StepRow label={tr('Paint coats', 'عدد أوجه الدهان')} value={s.finishes.coats} min={1} max={5} onChange={(v) => setSettings((x) => { x.finishes.coats = v })} />
          <StepRow label={tr('Coverage per litre', 'تغطية اللتر')} value={s.finishes.coverage} text={`${meters(s.finishes.coverage, 1)} ${unit.m2}`} min={4} max={20} step={0.5} onChange={(v) => setSettings((x) => { x.finishes.coverage = v })} />
          <StepRow label={tr('Waste allowance', 'نسبة الهالك')} value={s.finishes.wastePercent} text={`${Math.round(s.finishes.wastePercent)}%`} min={0} max={30} onChange={(v) => setSettings((x) => { x.finishes.wastePercent = v })} />
          <Toggle label={tr('Deduct doors and windows', 'خصم الأبواب والشبابيك')} value={s.finishes.deductOpenings} onChange={(v) => setSettings((x) => { x.finishes.deductOpenings = v })} />
          <Toggle label={tr('Include ceilings in paint', 'إضافة الأسقف للدهان')} value={s.finishes.includeCeilingInPaint} onChange={(v) => setSettings((x) => { x.finishes.includeCeilingInPaint = v })} />
        </Section>
      )}
      {trade === 'carpentry' && <>
        <Section title={tr('Skirting', 'الوزرة')}>
          <CmRow label={tr('Skirting height', 'ارتفاع الوزرة')} value={s.carpentry.skirtingHeight} min={0.03} max={0.3} step={0.01} onChange={(v) => setSettings((x) => { x.carpentry.skirtingHeight = v })} />
          <Toggle label={tr('Deduct door widths from skirting', 'خصم عرض الأبواب من الوزرة')} value={s.carpentry.deductDoorsFromSkirting} onChange={(v) => setSettings((x) => { x.carpentry.deductDoorsFromSkirting = v })} />
        </Section>
        <Heights trade="carpentry" />
      </>}
      {trade === 'furniture' && <>
        <Section footer={tr('Furniture sizes come from the catalogue or the scan, and can be edited per element.', 'مقاسات الأثاث من الكتالوج أو من المسح، ويمكن تعديلها لكل عنصر.')} />
        <Heights trade="furniture" />
      </>}
      {(trade === 'electrical' || trade === 'plumbing') && <Wiring s={s} trade={trade} />}
      <Look s={s} trade={trade as Trade} />
      <Section><Row label={tr('Restore defaults', 'استعادة القيم الافتراضية')} danger onClick={() => void reset()} /></Section>
    </Sheet>
  )
}

async function saveAndSwitch(l: 'ar' | 'en') {
  await session.value?.save()
  setLanguage(l)
}

function ElectricalSettings({ s }: { s: Settings }) {
  const e = s.electrical
  const set = <K extends keyof Electrical>(key: K, v: Electrical[K]) => setSettings((x) => { x.electrical[key] = v })
  const row = (label: string, key: keyof Electrical, min: number, max: number) => <CmRow label={label} value={e[key] as number} min={min} max={max} onChange={(v) => set(key, v as never)} />
  return (
    <>
      <Section title={tr('Standard heights (centre from floor)', 'الارتفاعات القياسية (من الأرض لمنتصف العنصر)')} footer={tr('Proposed elements take these heights automatically. Existing elements keep their real height.', 'العناصر المقترحة تأخذ هذه الارتفاعات تلقائيًا. العناصر القائمة تحتفظ بارتفاعها الحقيقي.')}>
        {row(tr('Switches', 'المفاتيح'), 'switchHeight', 0.3, 2)}
        {row(tr('Sockets', 'البرايز'), 'socketHeight', 0.1, 2)}
        {row(tr('Wall lights', 'إنارة الحائط (أبليك)'), 'wallLightHeight', 1, 2.8)}
        {row(tr('Low current (low)', 'تيار خفيف (منخفض)'), 'lowCurrentLowHeight', 0.1, 2)}
        {row(tr('Low current (high, TV)', 'تيار خفيف (مرتفع/تلفزيون)'), 'lowCurrentHighHeight', 0.5, 2.8)}
        {row(tr('Split AC below ceiling', 'تكييف سبليت تحت السقف'), 'splitACBelowCeiling', 0.05, 1)}
        {row(tr('Window AC', 'تكييف شباك'), 'windowACHeight', 0.5, 2.5)}
      </Section>
      <Section title={tr('Door rule', 'قاعدة الباب')} footer={tr('The switch goes on the handle side of the door when its hinge is known.', 'يوضع المفتاح ناحية مقبض الباب عند معرفة جهة المفصلات.')}>
        <Select label={tr('When a switch is near a door', 'عند وضع مفتاح قرب باب')} value={e.doorRule} options={catalog.doorRules.map((d) => [d.id, d.title])} onChange={(v) => set('doorRule', v)} />
        {row(tr('Distance from the door', 'المسافة من الباب'), 'doorOffset', 0.05, 0.6)}
        {row(tr('Rule applies within', 'تطبق القاعدة في حدود'), 'doorRuleRange', 0.1, 2)}
      </Section>
      <Section title={tr('Socket and switch', 'البريزة والمفتاح')}>
        <Select label={tr('Socket placed at a switch', 'بريزة في مكان مفتاح')} value={e.socketNearSwitch} options={catalog.socketActions.map((d) => [d.id, d.title])} onChange={(v) => set('socketNearSwitch', v)} />
        {row(tr('Counts as "at the switch" within', 'تعتبر في مكان المفتاح في حدود'), 'socketNearSwitchRange', 0.05, 1)}
        {row(tr('Shift left / right by', 'الإزاحة يمين / يسار'), 'socketShift', 0.05, 0.6)}
        {row(tr('Height when below the switch', 'الارتفاع عند وضعها أسفل المفتاح'), 'socketBelowHeight', 0.1, 1.2)}
      </Section>
      <Section title={tr('Checks', 'التحقق')}>
        <Toggle label={tr('Keep proposed elements out of doors and windows', 'منع وضع العناصر المقترحة داخل الأبواب والشبابيك')} value={e.avoidOpenings} onChange={(v) => set('avoidOpenings', v)} />
        {row(tr('Same plate when closer than', 'نفس الوش إذا كانت المسافة أقل من'), 'mergeDistance', 0.01, 0.3)}
      </Section>
      <Limits s={s} />
    </>
  )
}

function Limits({ s }: { s: Settings }) {
  return (
    <Section title={tr('Routes', 'المسارات')} footer={tr('Review preferences, not code requirements.', 'تفضيلات للمراجعة وليست اشتراطات كود.')}>
      <StepRow label={tr('Longest run before review', 'أقصى طول قبل المراجعة')} value={s.maxRunMeters} text={`${Math.round(s.maxRunMeters)} ${unit.m}`} min={5} max={100} step={5} onChange={(v) => setSettings((x) => { x.maxRunMeters = v })} />
      <StepRow label={tr('Bends before review', 'عدد الانحناءات قبل المراجعة')} value={s.maxBends} min={0} max={10} onChange={(v) => setSettings((x) => { x.maxBends = v })} />
    </Section>
  )
}

/** Wall elements at a fixed height, each with its own */
function Heights({ trade }: { trade: string }) {
  const list = catalog.items.filter((i) => i.trade === trade && i.mount === 'wall' && i.rule === 'fixed')
  if (!list.length) return null
  return (
    <Section title={tr('Wall element heights', 'ارتفاعات عناصر الحائط')}>
      {list.map((i) => (
        <CmRow key={i.id} label={i.title} value={settings.value.heightOverrides[i.id] ?? i.height ?? 0} min={0.05} max={2.8} onChange={(v) => setSettings((x) => {
          if (Math.abs(v - (i.height ?? 0)) < 0.001) delete x.heightOverrides[i.id]
          else x.heightOverrides[i.id] = v
        })} />
      ))}
    </Section>
  )
}

// MARK: - Runs

const conduitOf = (s: Settings, k: Named) => s.wiring.conduitMM[k.id] ?? k.conduit ?? 20
const conductorsOf = (s: Settings, k: Named) => s.wiring.conductors[k.id] ?? k.conductors ?? []
const underFloorOf = (s: Settings, k: Named) => k.id === 'drain' || (s.wiring.underFloor[k.id] ?? false)

function Wiring({ s, trade }: { s: Settings; trade: string }) {
  const kinds = [...catalog.kinds.filter((k) => k.trade === trade && k.id !== 'manual'), ...catalog.kinds.filter((k) => k.id === 'manual')]
  const summary = (k: Named) => [
    `Ø${conduitOf(s, k)}`, wireText(conductorsOf(s, k)), underFloorOf(s, k) ? tr('floor', 'أرضي') : tr('ceiling', 'سقف'),
    k.id !== 'manual' && s.wiring.disabled[k.id] ? tr('off', 'متوقف') : '',
  ].filter(Boolean).join(' · ')
  return (
    <Section title={tr('Runs', 'التمديدات')} footer={tr('Auto runs rise from each point into the ceiling (or drop under the floor when set), then go straight at right angles, sharing paths where they can. Each kind has its own conduit size and wires.', 'التمديدات التلقائية تطلع من كل نقطة إلى السقف (أو تنزل تحت الأرض إذا حُددت أرضية)، ثم تمشي بخطوط مستقيمة وزوايا قائمة وتشترك في المسار حيث أمكن. لكل نوع قطر خرطوم وأسلاك خاصة به.')}>
      {kinds.map((k) => (
        <Row key={k.id} icon={kindIcon[k.id] ?? 'route'} label={<>{k.title}<small>{summary(k)}</small></>} chevron onClick={() => openSheet((c) => <KindSheet id={k.id} close={c} />)}>
          {trade === 'electrical' && <ConductorDots list={conductorsOf(s, k)} />}
        </Row>
      ))}
      {trade === 'electrical' && <CmRow label={tr('Wire left in each box', 'طول السلك المتروك في كل علبة')} value={s.wiring.slack} min={0} max={1} onChange={(v) => setSettings((x) => { x.wiring.slack = v })} />}
      <CmRow label={tr('Runs below the ceiling', 'منسوب التمديد تحت السقف')} value={s.wiring.ceilingDrop} min={0} max={0.6} onChange={(v) => setSettings((x) => { x.wiring.ceilingDrop = v })} />
    </Section>
  )
}

const diameters = [16, 20, 25, 32, 40, 50, 63, 75, 110]

function KindSheet({ id, close }: { id: string; close: () => void }) {
  const s = settings.value
  const k = catalog.kinds.find((x) => x.id === id)!
  const pipe = id === 'water' || id === 'drain'
  const d = conduitOf(s, k)
  const sizes = diameters.includes(d) ? diameters : [...diameters, d].sort((a, b) => a - b)
  return (
    <Sheet title={k.title} close={close}>
      <Section footer={id === 'drain' ? tr('Drains always run under the floor; a WC gets 110 mm.', 'الصرف دائمًا أرضي؛ والمرحاض 110 مم.') : tr('Not ticked: the run goes up into the ceiling. Ticked: it goes down under the floor.', 'بدون علامة: التمديد يطلع إلى السقف. مع العلامة: ينزل تحت الأرض.')}>
        {id !== 'manual' && <Toggle label={tr('Lay automatically', 'تمديد تلقائي')} value={!s.wiring.disabled[id]} onChange={(v) => setSettings((x) => { if (v) delete x.wiring.disabled[id]; else x.wiring.disabled[id] = true })} />}
        <Select label={pipe ? tr('Pipe size', 'قطر الماسورة') : tr('Conduit size', 'قطر الخرطوم')} value={String(d)} options={sizes.map((v) => [String(v), `Ø${v} ${unit.mm}`])} onChange={(v) => setSettings((x) => { x.wiring.conduitMM[id] = Number(v) })} />
        <Toggle label={tr('Under the floor', 'تمديد أرضي')} value={underFloorOf(s, k)} disabled={id === 'drain'} onChange={(v) => setSettings((x) => { x.wiring.underFloor[id] = v })} />
      </Section>
      {!pipe && (
        <Section title={tr('Wires in each run', 'الأسلاك في كل تمديد')} footer={tr('Used for new runs of this kind. Each run can be changed on its own.', 'تُستخدم للتمديدات الجديدة من هذا النوع، ويمكن تعديل كل تمديد على حدة.')}>
          <ConductorEditor list={conductorsOf(s, k)} onChange={(list) => setSettings((x) => { x.wiring.conductors[id] = list })} />
        </Section>
      )}
      <Section><Row label={tr('Standard values', 'القيم القياسية')} danger onClick={() => setSettings((x) => {
        delete x.wiring.conduitMM[id]
        delete x.wiring.conductors[id]
        delete x.wiring.underFloor[id]
        delete x.wiring.disabled[id]
      })} /></Section>
    </Sheet>
  )
}

// MARK: - Wires

const wireColor = (id: string) => catalog.wireColors.find((c) => c.id === id)?.color ?? '#999'
export const isCable = (c: Conductor) => c.role === 'data' || c.role === 'signal'

export function ConductorDots({ list }: { list: Conductor[] }) {
  return <span class="dots">{list.map((c) => <i class={isCable(c) ? 'cable' : ''} style={{ background: wireColor(c.color) }} />)}</span>
}

const wireSizes = [0.75, 1, 1.5, 2.5, 4, 6, 10, 16, 25]

export function ConductorEditor({ list, onChange }: { list: Conductor[]; onChange: (l: Conductor[]) => void }) {
  const wire = (role: string, color: string, sizeMM2: number): Conductor => ({ role, color, sizeMM2, cable: '' })
  const next = (): Conductor => {
    const size = [...list].reverse().find((c) => !isCable(c))?.sizeMM2 ?? 2.5
    const roles = new Set(list.map((c) => c.role))
    if (!roles.has('line') && !roles.has('switched')) return wire('line', 'red', size)
    if (!roles.has('neutral')) return wire('neutral', 'black', size)
    if (!roles.has('earth')) return wire('earth', 'yellowGreen', size)
    return wire('line', 'brown', size)
  }
  const cable = (role: string, name: string, color: string): Conductor => ({ role, color, sizeMM2: 0, cable: name })
  const set = (i: number, c: Partial<Conductor>) => onChange(list.map((x, n) => (n === i ? { ...x, ...c } : x)))
  return (
    <>
      {list.map((c, i) => (
        <div class="row wirerow" key={i}>
          <span class="dots"><i class={isCable(c) ? 'cable' : ''} style={{ background: wireColor(c.color), width: '16px', height: '16px' }} /></span>
          {isCable(c)
            ? <input class="field" style={{ flex: 1, textAlign: 'start' }} value={c.cable} placeholder={tr('Cable', 'الكابل')} onInput={(e) => set(i, { cable: e.currentTarget.value })} />
            : <>
              <Select value={c.role} options={catalog.roles.filter((r) => r.id !== 'data' && r.id !== 'signal').map((r) => [r.id, r.title])} onChange={(role) => set(i, { role })} />
              <span class="rowlabel" />
              <Select value={String(c.sizeMM2)} options={[...new Set([...wireSizes, c.sizeMM2])].sort((a, b) => a - b).map((v) => [String(v), `${v} ${tr('mm²', 'مم²')}`])} onChange={(v) => set(i, { sizeMM2: Number(v) })} />
            </>}
          <Select value={c.color} options={catalog.wireColors.map((w) => [w.id, w.title])} onChange={(color) => set(i, { color })} />
          <button class="iconbtn" style={{ color: 'var(--red)', width: '32px' }} aria-label={tr('Delete', 'حذف')} onClick={() => onChange(list.filter((_, n) => n !== i))}><Icon name="trash" size={17} /></button>
        </div>
      ))}
      <Row icon="plusCircle" label={tr('Add a wire or cable', 'إضافة سلك أو كابل')} onClick={(e) => openMenu(e, [
        { label: tr('Wire', 'سلك'), action: () => onChange([...list, next()]) },
        { label: tr('Data cable (Cat6)', 'كابل شبكة (Cat6)'), action: () => onChange([...list, cable('data', 'Cat6', catalog.kinds.find((k) => k.id === 'data')?.conductors?.[0]?.color ?? 'blue')]) },
        { label: tr('TV cable (coax)', 'كابل دش (كواكسيال)'), action: () => onChange([...list, cable('signal', 'Coax', 'white')]) },
        { label: tr('Telephone cable', 'كابل تليفون'), action: () => onChange([...list, cable('signal', 'Tel 2P', 'grey')]) },
      ])} />
      {list.length > 0 && <div class="pad note">{tr(`${list.length} in this run: `, `${list.length} في هذا التمديد: `)}<span dir="ltr">{wireText(list)}</span></div>}
    </>
  )
}

// MARK: - Look on plans and in 3D

/** A colour kept as it is picked, saved when it settles */
function ColorRow({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  const [v, set] = useState(value)
  const timer = useRef(0)
  useEffect(() => set(value), [value])
  return (
    <label class="row">
      <span class="rowlabel">{label}</span>
      <input type="color" value={v} onInput={(e) => {
        const next = e.currentTarget.value
        set(next)
        clearTimeout(timer.current)
        timer.current = window.setTimeout(() => onChange(next), 250)
      }} />
    </label>
  )
}

function Look({ s, trade }: { s: Settings; trade: Trade }) {
  const scale = s.look.symbolScale[trade] ?? 1
  const layers = tradeInfo(trade).layers ?? []
  const keys: [string, string, string][] = layers.length
    ? layers.map((l) => [l, catalog.layers.find((x) => x.id === l)?.title ?? l, catalog.layers.find((x) => x.id === l)?.color ?? '#888888'])
    : [[trade, tr('Colour', 'اللون'), tradeInfo(trade).color ?? '#888888']]
  const ids = new Set(catalog.items.filter((i) => i.trade === trade).map((i) => i.id))
  const custom = s.look.symbolScale[trade] !== undefined || keys.some(([k]) => s.look.colors[k]) || Object.keys(s.look.sizes).some((k) => ids.has(k)) || Object.keys(s.look.bodyColors).some((k) => ids.has(k))
  return (
    <Section title={tr('Look on plans and in 3D', 'الشكل في المخططات والـ 3D')} footer={tr('Plans use CAD symbols; furniture and fixtures are drawn to size. The colours are used on plans, in 3D and in the exported files.', 'المخططات بها رموز أوتوكاد، والأثاث والأجهزة بمقاسها. الألوان تُستخدم في المخططات والـ 3D والملفات المصدّرة.')}>
      <div class="pad">
        <div class="hrow"><span class="grow">{tr('Plan symbol size', 'حجم الرموز في المخطط')}</span><span class="secondary num">{Math.round(scale * 100)}%</span></div>
        <input type="range" min={0.5} max={2.5} step={0.1} value={scale} onInput={(e) => {
          const v = Number(e.currentTarget.value)
          setSettings((x) => { if (Math.abs(v - 1) < 0.001) delete x.look.symbolScale[trade]; else x.look.symbolScale[trade] = v })
        }} />
      </div>
      {keys.map(([key, title, color]) => <ColorRow key={key} label={title} value={s.look.colors[key] ?? color} onChange={(v) => setSettings((x) => { x.look.colors[key] = v })} />)}
      <Row icon="cube" label={tr('Element sizes and colours', 'مقاسات وألوان العناصر')} chevron onClick={() => openSheet((c) => <ElementsSheet trade={trade} close={c} />)} />
      {custom && <Row label={tr('Standard look for this trade', 'الشكل القياسي لهذا التخصص')} danger onClick={() => setSettings((x) => {
        delete x.look.symbolScale[trade]
        for (const [k] of keys) delete x.look.colors[k]
        for (const id of ids) {
          delete x.look.sizes[id]
          delete x.look.bodyColors[id]
        }
      })} />}
    </Section>
  )
}

export const inkOf = (i: Named) => (i.layer && i.layer !== 'none' && catalog.layers.find((l) => l.id === i.layer)?.color) || (i.trade && tradeInfo(i.trade).color) || '#555'
const sizeText = (v: Vec3) => `${cm(v.x)} × ${cm(v.y)} × ${cm(v.z)} ${unit.cm}`

function ElementsSheet({ trade, close }: { trade: string; close: () => void }) {
  const look = settings.value.look
  return (
    <Sheet title={tradeInfo(trade).title} close={close} tall>
      {groupsOf(trade).map((g) => (
        <Section key={g.id} title={g.title}>
          {itemsIn(g.id).map((i) => (
            <button class="row" key={i.id} onClick={() => openSheet((c) => <ElementSheet id={i.id} close={c} />)}>
              <SymbolIcon type={i.id} size={40} color={inkOf(i)} />
              <span class="rowlabel">{i.title}<small class="num">{sizeText(look.sizes[i.id] ?? i.size!)}</small></span>
              {(look.sizes[i.id] || look.bodyColors[i.id]) && <span class="tick"><Icon name="sliders" size={17} /></span>}
              <span class="chev"><Icon name={forwardIcon} size={17} /></span>
            </button>
          ))}
        </Section>
      ))}
    </Sheet>
  )
}

function ElementSheet({ id, close }: { id: string; close: () => void }) {
  const look = settings.value.look
  const i = itemType(id), standard = i.size!
  const size = look.sizes[id] ?? standard
  const step = Math.max(standard.x, standard.z) < 0.3 ? 0.01 : 0.05
  const set = (key: keyof Vec3, v: number) => setSettings((x) => {
    const next = { ...size, [key]: v }
    if ((['x', 'y', 'z'] as const).every((k) => Math.abs(next[k] - standard[k]) < 0.0005)) delete x.look.sizes[id]
    else x.look.sizes[id] = next
  })
  return (
    <Sheet title={i.title} close={close}>
      <Section footer={tr('Left: the CAD symbol on plans and in PDF/DXF. Right: the 3D shape (turn it).', 'يسار: رمز الأوتوكاد في المخطط وملفات PDF و DXF. يمين: الشكل ثلاثي الأبعاد (حرّكه).')}>
        <div class="pad hrow nowrap" dir="ltr">
          <div class="symbolbox"><SymbolIcon type={id} size={90} color={inkOf(i)} /></div>
          <div class="grow"><ItemPreview type={id} look={JSON.stringify([size, look.bodyColors[id]])} /></div>
        </div>
      </Section>
      <Section title={tr('Size and colour', 'المقاس واللون')} footer={tr('Used for new and existing elements of this type, unless the scan measured the element.', 'يُستخدم لكل عناصر هذا النوع الجديدة والقائمة، إلا إذا قاس المسح العنصر.')}>
        <CmRow label={tr('Width', 'العرض')} value={size.x} min={0.01} max={6} step={step} onChange={(v) => set('x', v)} />
        <CmRow label={tr('Depth', 'العمق')} value={size.y} min={0.005} max={6} step={step} onChange={(v) => set('y', v)} />
        <CmRow label={tr('Height', 'الارتفاع')} value={size.z} min={0.005} max={4} step={step} onChange={(v) => set('z', v)} />
        <ColorRow label={tr('Main colour in 3D', 'اللون الأساسي في الـ 3D')} value={look.bodyColors[id] ?? i.body ?? '#dddddd'} onChange={(v) => setSettings((x) => { x.look.bodyColors[id] = v })} />
      </Section>
      {(look.sizes[id] || look.bodyColors[id]) && <Section><Row label={tr('Standard size and colour', 'المقاس واللون القياسيان')} danger onClick={() => setSettings((x) => {
        delete x.look.sizes[id]
        delete x.look.bodyColors[id]
      })} /></Section>}
    </Sheet>
  )
}

/** The 3D shape of an element on its own */
function ItemPreview({ type, look }: { type: string; look: string }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const view = useRef<{ show: (glb: Uint8Array) => void; dispose: () => void } | null>(null)
  const [ready, setReady] = useState(false)
  useEffect(() => {
    let alive = true
    void import('./view3d').then((m) => {
      if (!alive || !canvas.current) return
      view.current = m.modelViewer(canvas.current)
      setReady(true)
    })
    return () => {
      alive = false
      view.current?.dispose()
    }
  }, [])
  useEffect(() => {
    if (!ready) return
    try {
      view.current?.show(itemModel(type))
    } catch (e) {
      console.warn(e)
    }
  }, [type, look, ready])
  return <canvas ref={canvas} class="preview3d" />
}

/** An empty project holding one element, as a model */
function itemModel(typeId: string): Uint8Array {
  const i = itemType(typeId)
  const open = session.value?.project
  const blank = call<Project>('project.blank', { name: '-' })
  const z = i.mount === 'wall' ? 1 : i.mount === 'ceiling' ? 2.6 : 0
  blank.design.items = [{ id: blank.id, code: '', typeId, status: 'proposed', layer: i.layer ?? 'none', position: { x: 0, y: 0, z }, notes: '', rotation: 0, autoAdjusted: false, source: 'manual' }]
  try {
    call('project.open', { project: blank })
    return callBytes('export.glb:view')
  } finally {
    if (open) call('project.open', { project: open })
  }
}
