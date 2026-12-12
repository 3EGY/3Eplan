// Stairs: their controls, the same for a project's stairs and for those of a drawing (lengths in metres)
import { hexOf, rgbOf } from './cad'
import { call } from './core'
import { cm, tr, unit } from './i18n'
import type { Stair, Vec2 } from './model'
import { CmRow, cls, confirmDelete, Icon, IconButton, RepeatButton, Section, Segmented, Select, StepRow, Toggle } from './ui'

type Op = 'flip' | 'rotate' | 'scale' | 'unscale' | 'sane' | 'rise' | 'riser' | 'steps' | 'winders' | 'fit'
/** flip swaps its bottom and top; rotate takes degrees; scale and unscale go between drawing units and metres; fit takes
 *  the height of a step and finds how many are needed */
export const changeStair = (stair: Stair, op: Op, value?: number) => call<Stair>('stair.change', { stair, op, value })
const reshape = (stair: Stair, shape: Stair['shape']) => call<Stair>('stair.change', { stair, op: 'shape', shape })

/** What the core works out about a stair: steps of each flight, what is worth saying, and its steps from above */
interface StairInfo {
  riser: number; flights: number[]; fewest: number; landing: number; gap: number; keepsLength: boolean; good: boolean; advice: string
  steps: { points: number[]; landing: boolean }[]; path: number[]
}

export const stairTitle = (s: Stair) => tr(`Stairs ${s.id}`, `درج ${s.id}`)
export const leadsDown = (s: Stair) => s.base < -0.01
export const stairDetail = (s: Stair) => [
  tr(`${s.steps} steps`, `${s.steps} درجة`), tr(`riser ${cm(s.rise / Math.max(1, s.steps))} cm`, `القائم ${cm(s.rise / Math.max(1, s.steps))} سم`),
  leadsDown(s) ? tr('goes down', 'نازل') : tr('goes up', 'صاعد'),
].join(' · ')

export const movedStair = (s: Stair, by: Vec2): Stair => ({ ...s, start: { x: s.start.x + by.x, y: s.start.y + by.y } })

/** The stair from above, with the arrow that points up */
function Preview({ info }: { info: StairInfo }) {
  const pairs = (n: number[]) => n.flatMap((x, i) => (i % 2 ? [] : [[x, -n[i + 1]] as [number, number]]))
  const all = info.steps.flatMap((s) => pairs(s.points))
  if (!all.length) return null
  const xs = all.map((p) => p[0]), ys = all.map((p) => p[1])
  const x0 = Math.min(...xs), y0 = Math.min(...ys), w = Math.max(...xs) - x0, h = Math.max(...ys) - y0
  const size = Math.max(w, h), pad = size * 0.06
  const line = pairs(info.path), tip = line[line.length - 1], before = line[line.length - 2]
  const text = (p: [number, number][]) => p.map((q) => q.map((v) => v.toFixed(3)).join(',')).join(' ')
  const a = Math.atan2(tip[1] - before[1], tip[0] - before[0]), head = size * 0.06
  const corner = (turn: number): [number, number] => [tip[0] + head * Math.cos(a + turn), tip[1] + head * Math.sin(a + turn)]
  return (
    <svg class="stairview" dir="ltr" viewBox={`${x0 - pad} ${y0 - pad} ${w + 2 * pad} ${h + 2 * pad}`} role="img" aria-label={tr('The stairs from above', 'الدرج من أعلى')}>
      {info.steps.map((s) => <polygon class={s.landing ? 'landing' : ''} points={text(pairs(s.points))} />)}
      <polyline points={text(line)} />
      <circle cx={line[0][0]} cy={line[0][1]} r={size * 0.02} />
      <polygon class="tip" points={text([tip, corner(2.6), corner(-2.6)])} />
    </svg>
  )
}

export function StairPanel({ stair: s, onChange, onDelete, onMove, close }: {
  stair: Stair; onChange: (s: Stair) => void; onDelete: () => void; onMove?: () => void; close: () => void
}) {
  const info = call<StairInfo>('stair.info', { stair: s })
  const down = leadsDown(s), turned = s.shape !== 'straight', three = s.shape === 'threeFlights', corners = s.shape === 'lShape' || three
  const put = (part: Partial<Stair>) => onChange(changeStair({ ...s, ...part }, 'sane'))
  const change = (op: Op, value?: number) => onChange(changeStair(s, op, value))
  const button = (title: string, icon: string, act: () => void, danger = false) => <button class={danger ? 'btn small danger' : 'btn small'} onClick={act}><Icon name={icon} size={17} />{title}</button>
  const nudge = (x: number, y: number) => onChange(movedStair(s, { x: x * 0.05, y: y * 0.05 }))
  const remove = async () => { if (await confirmDelete(tr('Delete these stairs?', 'حذف هذا الدرج؟'))) onDelete() }
  const all = info.flights.reduce((x, y) => x + y, 0), [first, second] = info.flights
  return (
    <>
      <div class="head">
        <span class="stairway" title={tr('The way up', 'اتجاه الصعود')}><span style={{ transform: `rotate(${90 - (s.yaw * 180) / Math.PI}deg)` }}><Icon name="climb" size={22} /></span></span>
        <div class="t"><b>{stairTitle(s)}</b><small>{stairDetail(s)}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <Preview info={info} />
      <Segmented value={down ? 'down' : 'up'} onChange={(v) => put({ base: v === 'down' ? -s.rise : 0 })} options={[
        ['up', tr('Goes up from here', 'صاعد من هذا الدور')], ['down', tr('Goes down from here', 'نازل من هذا الدور')],
      ]} />
      <div class="actions wrap">
        {button(tr('Swap up and down', 'اعكس الصعود والنزول'), 'flip', () => change('flip'))}
        {button('90°', 'rotateLeft', () => change('rotate', 90))}
        {button('90°', 'rotate', () => change('rotate', -90))}
        {onMove && button(tr('Move', 'نقل'), 'move', onMove)}
        {button(tr('Delete', 'حذف'), 'trash', () => void remove(), true)}
      </div>

      <Section title={tr('Height and steps', 'الارتفاع والدرجات')} footer={<span class={cls('advice', !info.good && 'warn')}><Icon name={info.good ? 'ok' : 'warning'} size={16} />{info.advice}</span>}>
        <CmRow label={tr('Riser (height of a step)', 'ارتفاع القائم')} value={info.riser} min={0.08} max={0.3} step={0.005} onChange={(v) => change('riser', v)} />
        <StepRow label={tr('Steps', 'عدد الدرجات')} value={s.steps} min={info.fewest} max={100} onChange={(v) => change('steps', v)} />
        <CmRow label={tr('Total height', 'الارتفاع الكلي')} value={s.rise} min={0.1} max={20} step={0.05} onChange={(v) => change('rise', v)} />
        {!down && <CmRow label={tr('Level of the bottom', 'منسوب بداية الدرج')} value={s.base} min={0} max={30} step={0.05} onChange={(base) => put({ base })} />}
        <div class="pad">
          <p class="rowlabel" style={{ margin: '0 0 8px' }}>{tr('Set the steps for a riser of (cm)', 'احسب عدد الدرجات لقائم (سم)')}<small>{tr('keeping the total height', 'مع ثبات الارتفاع الكلي')}</small></p>
          <Segmented small ltr value={Math.round(info.riser * 100)} onChange={(v) => change('fit', v / 100)} options={[12, 13, 14, 15, 16, 17].map((v): [number, string] => [v, String(v)])} />
        </div>
        <Toggle label={tr('Keep its size on the plan when the steps change', 'ثبّت مساحته على المخطط عند تغيير العدد')} value={info.keepsLength} onChange={(keepLength) => put({ keepLength })} />
      </Section>

      <Section title={tr('Shape', 'الشكل')} footer={tr('The arrow on the stairs points up.', 'السهم المرسوم على الدرج يشير إلى اتجاه الصعود.')}>
        <div class="pad"><Segmented small value={s.shape} onChange={(shape) => onChange(reshape(s, shape))} options={[
          ['straight', tr('Straight', 'مستقيم')], ['lShape', tr('L', 'حرف L')], ['uShape', tr('U', 'حرف U')], ['threeFlights', tr('3 flights', '٣ قلبات')],
        ]} /></div>
        {turned && <div class="pad"><Segmented small ltr value={s.turnsRight ? 1 : 0} onChange={(v) => put({ turnsRight: v === 1 })} options={[[0, tr('Turns left', 'يلف يسارًا')], [1, tr('Turns right', 'يلف يمينًا')]]} /></div>}
        {corners && <Select label={tr('At the corner', 'عند الركن')} value={String(s.winders && s.winders > 1 ? s.winders : 0)} onChange={(v) => change('winders', Number(v))} options={[
          ['0', tr('A landing', 'بسطة')], ['2', tr('2 winding steps', 'درجتان مروحيتان')], ['3', tr('3 winding steps', '٣ درجات مروحية')],
        ]} />}
        {turned && <StepRow label={tr('Steps of the first flight', 'درجات القلبة الأولى')} value={first} min={1} max={three ? all - second - 1 : all - 1} onChange={(v) => put(three ? { firstSteps: v, middleSteps: second } : { firstSteps: v })} />}
        {three && <StepRow label={tr('Steps of the middle flight', 'درجات القلبة الوسطى')} value={second} min={1} max={all - first - 1} onChange={(v) => put({ firstSteps: first, middleSteps: v })} />}
        {turned && <div class="row"><span class="rowlabel">{tr('Steps of the last flight', 'درجات القلبة الأخيرة')}</span><b>{info.flights[info.flights.length - 1]}</b></div>}
      </Section>

      <Section title={tr('Sizes', 'المقاسات')}>
        <CmRow label={tr('Width', 'عرض القلبة')} value={s.width} min={0.3} max={10} step={0.05} onChange={(width) => put({ width })} />
        <CmRow label={tr('Tread (depth of a step)', 'عمق النائم')} value={s.tread} min={0.1} max={2} step={0.01} onChange={(tread) => put({ tread })} />
        {turned && <CmRow label={three ? tr('Width of the middle flight', 'عرض القلبة الوسطى') : s.shape === 'lShape' ? tr('Width of the second flight', 'عرض القلبة الثانية') : tr('Depth of the landing', 'عمق البسطة')} value={info.landing} min={0.3} max={10} step={0.05} onChange={(landing) => put({ landing })} />}
        {(s.shape === 'uShape' || three) && <CmRow label={three ? tr('Stair well', 'فراغ بئر السلم') : tr('Gap between the flights', 'الفراغ بين القلبتين')} value={info.gap} min={0} max={6} step={0.05} onChange={(gap) => put({ gap })} />}
      </Section>

      <Section title={tr('How it is built', 'طريقة البناء')}>
        <Select label={tr('Under the steps', 'تحت الدرجات')} value={s.under ?? 'slab'} onChange={(v) => put({ under: v as Stair['under'] })} options={[
          ['slab', tr('Sloping slab', 'بلاطة مائلة')], ['solid', tr('Solid to the floor', 'مصمت حتى الأرض')], ['treads', tr('Treads only', 'نوائم معلّقة')],
        ]} />
        {(s.under ?? 'slab') === 'slab' && <CmRow label={tr('Thickness of the slab', 'سُمك بلاطة الدرج')} value={s.waist ?? 0.15} min={0.05} max={0.6} step={0.01} onChange={(waist) => put({ waist })} />}
        <CmRow label={tr('Nosing', 'بروز حافة الدرجة')} value={s.nosing ?? 0} min={0} max={0.08} step={0.005} onChange={(nosing) => put({ nosing })} />
        <div class="row">
          <span class="rowlabel">{tr('Colour', 'اللون')}</span>
          {s.color && <button class="textbtn" onClick={() => put({ color: undefined })}>{tr('Usual colour', 'اللون المعتاد')}</button>}
          <input type="color" value={s.color ? hexOf(s.color) : '#ccbda3'} aria-label={tr('Colour', 'اللون')} onChange={(e) => put({ color: rgbOf(e.currentTarget.value) })} />
        </div>
      </Section>

      <Section title={tr('Rail', 'الدرابزين')} footer={tr('Right and left as seen while climbing.', 'اليمين واليسار بالنسبة للصاعد على الدرج.')}>
        <div class="pad"><Segmented small value={s.rail ?? 'off'} onChange={(rail) => put({ rail })} options={[
          ['off', tr('None', 'بدون')], ['right', tr('Right', 'يمين')], ['left', tr('Left', 'يسار')], ['both', tr('Both', 'الجانبان')],
        ]} /></div>
        {s.rail && s.rail !== 'off' && <CmRow label={tr('Height of the rail', 'ارتفاع الدرابزين')} value={s.railHeight ?? 0.9} min={0.3} max={1.5} step={0.05} onChange={(railHeight) => put({ railHeight })} />}
      </Section>

      <div class="nudge" dir="ltr">
        <RepeatButton icon="up" label={tr('Up', 'لأعلى')} onPress={() => nudge(0, 1)} />
        <div class="hrow nowrap">
          <RepeatButton icon="chevronLeft" label={tr('Left', 'يسار')} onPress={() => nudge(-1, 0)} />
          <span class="note">5 {unit.cm}</span>
          <RepeatButton icon="chevronRight" label={tr('Right', 'يمين')} onPress={() => nudge(1, 0)} />
        </div>
        <RepeatButton icon="down" label={tr('Down', 'لأسفل')} onPress={() => nudge(0, -1)} />
      </div>
    </>
  )
}
