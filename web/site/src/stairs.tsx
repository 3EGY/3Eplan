// Stairs: their controls, the same for a project's stairs and for those of a drawing (lengths in metres)
import { call } from './core'
import { cm, tr, unit } from './i18n'
import type { Stair, Vec2 } from './model'
import { CmRow, confirmDelete, Icon, IconButton, RepeatButton, Section, Segmented, StepRow } from './ui'

/** flip swaps its bottom and top; rotate takes degrees; scale and unscale go between drawing units and metres */
export const changeStair = (stair: Stair, op: 'flip' | 'rotate' | 'scale' | 'unscale' | 'sane', value?: number) => call<Stair>('stair.change', { stair, op, value })
export const stairTitle = (s: Stair) => tr(`Stairs ${s.id}`, `درج ${s.id}`)
export const leadsDown = (s: Stair) => s.base < -0.01
export const stairDetail = (s: Stair) => [
  tr(`${s.steps} steps`, `${s.steps} درجة`), tr(`step height ${cm(s.rise / Math.max(1, s.steps))} cm`, `ارتفاع الدرجة ${cm(s.rise / Math.max(1, s.steps))} سم`),
  leadsDown(s) ? tr('goes down', 'نازل') : tr('goes up', 'صاعد'),
].join(' · ')

export const movedStair = (s: Stair, by: Vec2): Stair => ({ ...s, start: { x: s.start.x + by.x, y: s.start.y + by.y } })

export function StairPanel({ stair: s, onChange, onDelete, onMove, close }: {
  stair: Stair; onChange: (s: Stair) => void; onDelete: () => void; onMove?: () => void; close: () => void
}) {
  const down = leadsDown(s), turned = s.shape !== 'straight'
  const put = (part: Partial<Stair>) => {
    const next = { ...s, ...part }
    // A stair going down hangs below the floor by its whole rise
    if (down && part.rise !== undefined) next.base = -next.rise
    onChange(changeStair(next, 'sane'))
  }
  const button = (title: string, icon: string, act: () => void, danger = false) => <button class={danger ? 'btn small danger' : 'btn small'} onClick={act}><Icon name={icon} size={17} />{title}</button>
  const nudge = (x: number, y: number) => onChange(movedStair(s, { x: x * 0.05, y: y * 0.05 }))
  const remove = async () => { if (await confirmDelete(tr('Delete these stairs?', 'حذف هذا الدرج؟'))) onDelete() }
  return (
    <>
      <div class="head">
        <span class="stairway" title={tr('The way up', 'اتجاه الصعود')}><span style={{ transform: `rotate(${90 - (s.yaw * 180) / Math.PI}deg)` }}><Icon name="climb" size={22} /></span></span>
        <div class="t"><b>{stairTitle(s)}</b><small>{stairDetail(s)}</small></div>
        <IconButton icon="close" label={tr('Close', 'إغلاق')} onClick={close} />
      </div>
      <Segmented value={down ? 'down' : 'up'} onChange={(v) => put({ base: v === 'down' ? -s.rise : 0 })} options={[
        ['up', tr('Goes up from here', 'صاعد من هذا الدور')], ['down', tr('Goes down from here', 'نازل من هذا الدور')],
      ]} />
      <div class="actions wrap">
        {button(tr('Swap up and down', 'اعكس الصعود والنزول'), 'flip', () => onChange(changeStair(s, 'flip')))}
        {button('90°', 'rotateLeft', () => onChange(changeStair(s, 'rotate', 90)))}
        {button('90°', 'rotate', () => onChange(changeStair(s, 'rotate', -90)))}
        {onMove && button(tr('Move', 'نقل'), 'move', onMove)}
        {button(tr('Delete', 'حذف'), 'trash', () => void remove(), true)}
      </div>
      <Section footer={tr('The arrow on the stairs points up.', 'السهم المرسوم على الدرج يشير إلى اتجاه الصعود.')}>
        <div class="pad"><Segmented small value={s.shape} onChange={(shape) => put({ shape })} options={[
          ['straight', tr('Straight', 'مستقيم')], ['lShape', tr('L-shaped', 'حرف L')], ['uShape', tr('Two flights', 'قلبتان')],
        ]} /></div>
        {turned && <div class="pad"><Segmented small ltr value={s.turnsRight ? 1 : 0} onChange={(v) => put({ turnsRight: v === 1 })} options={[[0, tr('Turns left', 'يلف يسارًا')], [1, tr('Turns right', 'يلف يمينًا')]]} /></div>}
        <StepRow label={tr('Steps', 'عدد الدرجات')} value={s.steps} min={turned ? 3 : 2} max={100} onChange={(steps) => put({ steps, firstSteps: undefined })} />
        {turned && s.steps > 3 && <StepRow label={tr('Steps before the landing', 'درجات قبل البسطة')} value={s.firstSteps ?? Math.max(1, Math.floor((s.steps - 1) / 2))} min={1} max={s.steps - 2} onChange={(firstSteps) => put({ firstSteps })} />}
        <CmRow label={tr('Height climbed', 'الارتفاع الكلي')} value={s.rise} min={0.1} max={20} step={0.05} onChange={(rise) => put({ rise })} />
        <CmRow label={tr('Width', 'العرض')} value={s.width} min={0.3} max={10} step={0.05} onChange={(width) => put({ width })} />
        <CmRow label={tr('Depth of a step', 'عمق الدرجة (النايمة)')} value={s.tread} min={0.1} max={2} step={0.01} onChange={(tread) => put({ tread })} />
        {turned && <CmRow label={tr('Depth of the landing', 'عمق البسطة')} value={s.landing ?? s.width} min={0.3} max={10} step={0.05} onChange={(landing) => put({ landing })} />}
        {s.shape === 'uShape' && <CmRow label={tr('Gap between the flights', 'الفراغ بين القلبتين')} value={s.gap ?? 0} min={0} max={5} step={0.05} onChange={(gap) => put({ gap })} />}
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
