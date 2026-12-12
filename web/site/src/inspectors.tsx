// Editing walls, doors, windows, columns and notes (as in the app's Editor/Inspector)
import { useState } from 'preact/hooks'
import { call } from './core'
import { columnTitle, isArabic, L, mm, openingTitle, styleKinds, styleTitle, tr, unit } from './i18n'
import type { Annotation, Column, Opening, OpeningFill, Wall } from './model'
import { cornerGaps, dot, leftDirection, usualGlass, wallDirection } from './model'
import { savePhoto, showPhoto, StoredImage } from './photos'
import type { Session } from './state'
import { settings } from './state'
import { attempt, cls, confirmDelete, Icon, MmRow, NumberField, pickFiles, RepeatButton, Row, Section, Segmented, Select, Sheet, toast, Toggle, usePref } from './ui'

const cancelButton = (close: () => void) => <button class="textbtn" onClick={close}>{L('Cancel')}</button>
const saveButton = (save: () => void, disabled = false) => <button class="textbtn bold" disabled={disabled} onClick={save}>{L('Save')}</button>

// MARK: - Doors and windows

export function newOpening(session: Session, wall: Wall, kind: 'door' | 'window', along?: number): Opening {
  const width = Math.min(kind === 'door' ? 0.9 : 1.2, wall.length)
  const center = Math.min(Math.max(along ?? wall.length / 2, width / 2), Math.max(wall.length - width / 2, width / 2))
  return {
    id: (kind === 'door' ? 'D' : 'WIN') + crypto.randomUUID().slice(0, 4).toUpperCase(), kind, wallId: wall.id, centerOffset: center, width,
    height: kind === 'door' ? Math.min(2.1, wall.height) : 1.2, sillHeight: kind === 'door' ? 0 : 0.9, style: kind === 'door' ? 'swingDoor' : 'slidingWindow',
  }
}

export function OpeningSheet({ session, opening, close }: { session: Session; opening: Opening; close: () => void }) {
  const [o, set] = useState<Opening>(opening)
  const plan = session.plan
  const isNew = !plan.openings.some((x) => x.id === opening.id)
  const wall = plan.walls.find((w) => w.id === o.wallId)
  const clamp = (x: Opening): Opening => {
    if (!wall) return x
    const width = Math.min(Math.max(x.width, 0.1), wall.length)
    const height = Math.min(Math.max(x.height, 0.1), wall.height)
    return {
      ...x, width, height, sillHeight: Math.min(Math.max(x.sillHeight, 0), Math.max(0, wall.height - height)),
      centerOffset: Math.min(Math.max(x.centerOffset, width / 2), Math.max(wall.length - width / 2, width / 2)),
    }
  }
  const change = (c: Partial<Opening>) => set(clamp({ ...o, ...c }))
  const gaps = wall ? cornerGaps({ ...plan, openings: [o] }, o) : null
  const setLeft = (left: number) => {
    if (!wall) return
    const fromEnd = dot(wallDirection(wall), leftDirection(wall)) > 0
    change({ centerOffset: fromEnd ? wall.length - left - o.width / 2 : left + o.width / 2 })
  }
  const setKind = (kind: Opening['kind']) => change({ kind, style: o.style && styleKinds[kind].includes(o.style) ? o.style : undefined, ...(kind !== 'window' ? { sillHeight: 0 } : {}) })
  const save = () => {
    const saved = clamp(o)
    attempt(() => session.edit((d) => {
      const i = d.plan.openings.findIndex((x) => x.id === saved.id)
      if (i >= 0) d.plan.openings[i] = saved
      else d.plan.openings.push(saved)
    }))
    close()
  }
  const applyToAll = () => {
    const { opacity, above, below } = o
    session.edit((d) => { for (const x of d.plan.openings) if (x.kind === 'window') Object.assign(x, { opacity, above, below }) })
    toast(tr('Applied to every window', 'تم التطبيق على كل الشبابيك'))
  }
  const remove = async () => {
    if (!(await confirmDelete(L('Delete this door or window?')))) return
    session.edit((d) => { d.plan.openings = d.plan.openings.filter((x) => x.id !== o.id) })
    close()
  }
  const hinged = ['swingDoor', 'foldingDoor', 'casementWindow'].includes(o.style ?? '')
  return (
    <Sheet title={isNew ? L('Add door or window') : openingTitle(o)} close={close} left={cancelButton(close)} right={saveButton(save)}>
      <Section>
        <div class="pad"><Segmented value={o.kind} onChange={setKind} options={[['door', L('Door')], ['window', L('Window')], ['opening', L('Opening')]]} /></div>
        {styleKinds[o.kind].length > 0 && <Select label={L('Style')} value={o.style ?? ''} options={[['', L('Not set')], ...styleKinds[o.kind].map((s): [string, string] => [s, styleTitle(s)])]} onChange={(s) => change({ style: s || undefined })} />}
      </Section>
      {hinged && (
        <Section footer={L('Left and right are as seen standing in this room, facing the wall.')}>
          <div class="row"><span class="rowlabel">{L('Hinge side')}</span><Segmented small ltr value={o.hinge ?? 'left'} onChange={(hinge) => change({ hinge })} options={[['left', L('Left')], ['right', L('Right')]]} /></div>
          {o.style === 'swingDoor' && <div class="row"><span class="rowlabel">{L('Opens')}</span><Segmented small value={o.opensOutward ? 'out' : 'in'} onChange={(v) => change({ opensOutward: v === 'out' })} options={[['in', L('Inward')], ['out', L('Outward')]]} /></div>}
        </Section>
      )}
      <Section title={L('Position')}>
        {gaps && <MmRow label={L('From left corner')} value={gaps.left} onChange={setLeft} />}
        {gaps && (
          <div class="pad hrow nowrap" dir="ltr">
            {[-100, -10, 10, 100].map((s) => <RepeatButton class="wide-rep" label={s > 0 ? `+${s}` : `${s}`} onPress={() => setLeft(gaps.left + s / 1000)} />)}
          </div>
        )}
        {gaps && <Row label={L('From right corner')} detail={`${mm(gaps.right)} ${unit.mm}`} />}
      </Section>
      <Section title={L('Dimensions')}>
        <MmRow label={L('Width')} value={o.width} onChange={(width) => change({ width })} />
        <MmRow label={L('Height')} value={o.height} onChange={(height) => change({ height })} />
        {o.kind === 'window' && <MmRow label={L('Sill height')} value={o.sillHeight} onChange={(sillHeight) => change({ sillHeight })} />}
      </Section>
      {o.kind === 'window' && (
        <Section title={tr('Glass and masonry in 3D', 'الزجاج والمباني في 3D')} footer={tr('What closes the wall over the window and under it.', 'ما يسد الحائط فوق الشباك وتحته.')}>
          <TransparencyRow value={o.opacity ?? usualGlass} onChange={(opacity) => change({ opacity })} />
          <FillRow label={tr('Above the window', 'فوق الشباك')} value={o.above ?? 'wall'} onChange={(above) => change({ above })} />
          <FillRow label={tr('Below the window', 'تحت الشباك')} value={o.below ?? 'wall'} onChange={(below) => change({ below })} />
          {plan.openings.filter((x) => x.kind === 'window').length > (isNew ? 0 : 1) && <Row icon="window" label={tr('Apply to every window', 'تطبيق على كل الشبابيك')} onClick={applyToAll} />}
        </Section>
      )}
      {o.kind !== 'window' && (
        <Section>
          <FillRow label={o.kind === 'door' ? tr('Above the door', 'فوق الباب') : tr('Above the opening', 'فوق الفتحة')} value={o.above ?? 'wall'} onChange={(above) => change({ above })} />
        </Section>
      )}
      {wall && <Section><Row label={L('Wall')} detail={<span dir="ltr">{`${wall.id} · ${mm(wall.length)} × ${mm(wall.height)} ${unit.mm}`}</span>} /></Section>}
      {!isNew && <Section><Row label={L('Delete this door or window')} danger onClick={() => void remove()} /></Section>}
    </Sheet>
  )
}

/** How see-through: 0% is solid */
export function TransparencyRow({ value, onChange }: { value: number; onChange: (opacity: number) => void }) {
  const clear = Math.round((1 - value) * 100)
  return (
    <label class="row">
      <span class="rowlabel">{tr('Transparency', 'الشفافية')}</span>
      <input type="range" min={0} max={95} step={5} value={clear} style={{ width: '42%' }} aria-label={tr('Transparency', 'الشفافية')} onInput={(e) => onChange(1 - Number(e.currentTarget.value) / 100)} />
      <b class="num" dir="ltr" style={{ minWidth: '44px', textAlign: 'center' }}>{clear}%</b>
    </label>
  )
}

export const fillTitles: [OpeningFill, string][] = [['wall', tr('Masonry', 'مباني')], ['glass', tr('Glass', 'زجاج')], ['open', tr('Nothing', 'بدون')]]
export function FillRow({ label, value, onChange }: { label: string; value: OpeningFill; onChange: (v: OpeningFill) => void }) {
  return <div class="row"><span class="rowlabel">{label}</span><Segmented small value={value} onChange={onChange} options={fillTitles} /></div>
}

// MARK: - Columns

export function ColumnSheet({ session, column, close }: { session: Session; column: Column; close: () => void }) {
  const [c, set] = useState<Column>(column)
  const isNew = !session.plan.columns.some((x) => x.id === column.id)
  const editable = c.wallIds.length === 0
  const change = (x: Partial<Column>) => set({ ...c, ...x })
  const move = (u: number, v: number) => {
    const cos = Math.cos(c.yaw), sin = Math.sin(c.yaw)
    change({ center: { x: c.center.x + cos * u - sin * v, y: c.center.y + sin * u + cos * v } })
  }
  const save = () => {
    attempt(() => session.edit((d) => {
      const i = d.plan.columns.findIndex((x) => x.id === c.id)
      if (i >= 0) d.plan.columns[i] = c
      else d.plan.columns.push(c)
    }))
    close()
  }
  const remove = async () => {
    if (!(await confirmDelete(editable ? L('Delete this column?') : L('Remove column tag?'), '', editable ? L('Delete') : L('Remove tag')))) return
    session.edit((d) => { d.plan.columns = d.plan.columns.filter((x) => x.id !== c.id) })
    close()
  }
  return (
    <Sheet title={isNew ? L('Add column') : columnTitle(c)} close={close} left={cancelButton(close)} right={editable ? saveButton(save) : undefined}>
      {editable ? (
        <>
          <Section><div class="pad"><Segmented value={c.kind} onChange={(kind) => change({ kind })} options={[['pilaster', L('On wall')], ['freestanding', L('Freestanding')]]} /></div></Section>
          <Section title={L('Dimensions')}>
            <MmRow label={L('Width')} value={c.width} min={50} onChange={(width) => change({ width })} />
            <MmRow label={L('Depth')} value={c.depth} min={50} onChange={(depth) => change({ depth })} />
            <MmRow label={L('Height')} value={c.height} min={50} onChange={(height) => change({ height })} />
            <Row icon="rotate" label={L('Rotate 90°')} onClick={() => change({ yaw: c.yaw + Math.PI / 2, width: c.depth, depth: c.width })} />
          </Section>
          <Section title={L('Position')} footer={L("Check the result on the floor plan. Directions follow the column's own width and depth.")}>
            <div class="nudge" dir="ltr">
              <RepeatButton icon="up" label={tr('Up', 'لأعلى')} onPress={() => move(0, 0.05)} />
              <div class="hrow nowrap">
                <RepeatButton icon="chevronLeft" label={L('Left')} onPress={() => move(-0.05, 0)} />
                <span class="note">{L('5 cm')}</span>
                <RepeatButton icon="chevronRight" label={L('Right')} onPress={() => move(0.05, 0)} />
              </div>
              <RepeatButton icon="down" label={tr('Down', 'لأسفل')} onPress={() => move(0, -0.05)} />
            </div>
          </Section>
        </>
      ) : (
        <Section footer={L("This column was detected from the scanned walls, so its size follows the walls. If it isn't really a column (for example a bump in the wall), you can remove the tag; the walls don't change.")}>
          <Row label={L('Dimensions')} detail={<span dir="ltr">{`${mm(c.width)} × ${mm(c.depth)} ${unit.mm}`}</span>} />
          <Row label={L('Walls')} detail={c.wallIds.join(isArabic ? '، ' : ', ')} />
        </Section>
      )}
      {!isNew && <Section><Row label={editable ? L('Delete this column') : L('Not a column — remove tag')} danger onClick={() => void remove()} /></Section>}
    </Sheet>
  )
}

// MARK: - Notes and measurements

export function AnnotationSheet({ session, annotation, close }: { session: Session; annotation: Annotation; close: () => void }) {
  const [a, set] = useState<Annotation>(annotation)
  const isNew = !session.plan.annotations.some((x) => x.id === annotation.id)
  const project = session.project.id
  const addPhotos = async () => {
    const files = await pickFiles('image/*', true)
    const paths: string[] = []
    for (const f of files) paths.push(await savePhoto(project, f))
    if (paths.length) set((x) => ({ ...x, photos: [...x.photos, ...paths] }))
  }
  const save = () => {
    attempt(() => session.edit((d) => {
      const i = d.plan.annotations.findIndex((x) => x.id === a.id)
      if (i >= 0) d.plan.annotations[i] = a
      else d.plan.annotations.push(a)
    }))
    close()
  }
  const remove = async () => {
    if (!(await confirmDelete(L('Delete this annotation') + (isArabic ? '؟' : '?')))) return
    session.edit((d) => { d.plan.annotations = d.plan.annotations.filter((x) => x.id !== a.id) })
    close()
  }
  const title = isNew ? L('New note') : a.kind === 'note' ? L('Note %lld', a.number) : L('Measurement %lld', a.number)
  const p = a.position
  return (
    <Sheet title={title} close={close} left={cancelButton(close)} right={saveButton(save)}>
      {a.kind === 'measurement' && a.distance !== undefined && <Section title={L('Measure')}><Row label={L('Distance')} detail={`${mm(a.distance)} ${unit.mm}`} /></Section>}
      <Section title={L('Note')}>
        <div class="pad"><textarea class="field" dir="auto" value={a.text} placeholder={a.kind === 'note' ? L('e.g. TV cabinet on this wall, 3 outlets') : L('What is this measurement for? (optional)')} onInput={(e) => set({ ...a, text: e.currentTarget.value })} /></div>
      </Section>
      <Section title={L('Photos')}>
        {a.photos.length > 0 && (
          <div class="pad"><div class="photos">{a.photos.map((path) => (
            <div class="ph" key={path}>
              <StoredImage project={project} path={path} onClick={() => showPhoto(project, path)} />
              <button class="x" aria-label={L('Remove photo')} onClick={() => set({ ...a, photos: a.photos.filter((x) => x !== path) })}><Icon name="close" size={16} /></button>
            </div>
          ))}</div></div>
        )}
        <Row icon="image" label={L('Choose from library')} onClick={() => void addPhotos()} />
      </Section>
      <Section footer={L('In mm, with the floor at 0. This is included in the export for AI.')}>
        <Row label={L('Position')} detail={L('x %@  y %@  height %@', mm(p.x), mm(p.y), mm(p.z))} />
      </Section>
      {!isNew && <Section><Row label={L('Delete this annotation')} danger onClick={() => void remove()} /></Section>}
    </Sheet>
  )
}

// MARK: - Walls

export interface WallInfo {
  id: string; length: number; rightSign: number; leftEnd: 'start' | 'end'; skew: number; corners: { end: string; wall: string; degrees: number }[]
  neighbours: { start?: string; end?: string }; followsThickness: boolean; followsHeight: boolean
}
export const wallInfo = (id: string) => call<WallInfo>('wall.info', { id })

export type WallTool = 'move' | 'length' | 'thickness' | 'height' | 'rotate'
export const wallTools: [WallTool, string, string][] = [
  ['move', tr('Move', 'تحريك'), 'move'], ['length', tr('Length', 'الطول'), 'length'], ['thickness', tr('Thickness', 'السُمك'), 'thickness'],
  ['height', tr('Height', 'الارتفاع'), 'height'], ['rotate', tr('Rotate', 'تدوير'), 'rotate'],
]
export const pivotKey = 'wallTools.pivotLeft'

/** The controls of one wall tool; every press changes the wall at once */
export function WallToolPanel({ tool, wall, perform }: { tool: WallTool; wall: Wall; perform: (op: Record<string, unknown>) => void }) {
  const [lengthStep, setLengthStep] = usePref('wallTools.lengthStepCM', 5)
  const [sizeStep, setSizeStep] = usePref('wallTools.sizeStepCM', 1)
  const [heightStep, setHeightStep] = usePref('wallTools.heightStepCM', 5)
  const [rotateStep, setRotateStep] = usePref('wallTools.rotateStepCM', 5)
  const [followers, setFollowers] = usePref('wallTools.followers', true)
  const [snap, setSnap] = usePref('wallTools.snap', true)
  const [pivotLeft, setPivotLeft] = usePref(pivotKey, true)
  const info = wallInfo(wall.id)
  const building = settings.value.building
  const steps = (list: number[], value: number, set: (v: number) => void) =>
    <Segmented small ltr value={value} onChange={set} options={list.map((c) => [c, tr(`${c} cm`, `${c} سم`)])} />
  const big = (v: number) => <span class="big">{mm(v)}<small>{unit.mm}</small></span>
  const chip = (title: string, icon: string, on: boolean, set: (v: boolean) => void) =>
    <button class={cls('chip', 'small', on && 'on')} aria-pressed={on} onClick={() => set(!on)}><Icon name={icon} size={15} />{title}</button>

  if (tool === 'length') {
    const end = (left: boolean) => {
      const neighbour = info.neighbours[left === (info.leftEnd === 'start') ? 'start' : 'end']
      const side = left ? tr('Left end', 'الطرف الأيسر') : tr('Right end', 'الطرف الأيمن')
      const go = (sign: number) => perform({ kind: 'extend', end: left ? 'left' : 'right', value: (sign * lengthStep) / 100, followers })
      return (
        <div class="endbox">
          <span dir="auto">{neighbour ? `${side} · ${neighbour}` : side}</span>
          <div class="hrow nowrap"><RepeatButton class="wide-rep" icon="minus" label="−" onPress={() => go(-1)} /><RepeatButton class="wide-rep" icon="plus" label="+" onPress={() => go(1)} /></div>
        </div>
      )
    }
    return (
      <div class="panel">
        <div class="hrow"><span class="grow">{big(wall.length)}</span>{steps([1, 5, 10, 50], lengthStep, setLengthStep)}</div>
        <div class="hrow nowrap" dir="ltr">{end(true)}{end(false)}</div>
        <div>{chip(tr('Joined walls move', 'الحوائط المتصلة تتحرك'), 'link', followers, setFollowers)}</div>
        <span class="note">{followers
          ? tr('The wall at that end moves with it, so the room stays closed. Left and right as you stand in the room facing the wall.', 'الحائط عند هذا الطرف يتحرك معه فتبقى الغرفة مغلقة. اليسار واليمين وأنت واقف في الغرفة ووجهك للحائط.')
          : tr('Only this wall changes; the wall at that end stays where it is. Left and right as you stand in the room facing the wall.', 'يتغير هذا الحائط وحده، والحائط عند الطرف يبقى مكانه. اليسار واليمين وأنت واقف في الغرفة ووجهك للحائط.')}</span>
      </div>
    )
  }
  if (tool === 'thickness' || tool === 'height') {
    const thick = tool === 'thickness'
    const value = thick ? wall.thickness : wall.height, step = (thick ? sizeStep : heightStep) / 100
    const linked = thick ? info.followsThickness : info.followsHeight
    const own = mm(thick ? building.wallThickness : building.wallHeight)
    return (
      <div class="panel">
        <div class="hrow nowrap" dir="ltr">
          <RepeatButton class="wide-rep" icon="minus" label="−" onPress={() => perform({ kind: tool, value: value - step })} />
          <span class="grow" style={{ textAlign: 'center' }}>{big(value)}</span>
          <RepeatButton class="wide-rep" icon="plus" label="+" onPress={() => perform({ kind: tool, value: value + step })} />
        </div>
        <div class="hrow"><span class="note">{tr('Step', 'الخطوة')}</span>{thick ? steps([1, 2, 5], sizeStep, setSizeStep) : steps([1, 5, 10], heightStep, setHeightStep)}</div>
        <label class="hrow nowrap"><span class="grow">{tr(`Linked to building settings (${own} mm)`, `مرتبط بإعدادات المباني (${own} مم)`)}</span><input type="checkbox" class="switch" checked={linked} onChange={(e) => perform({ kind: thick ? 'linkThickness' : 'linkHeight', linked: e.currentTarget.checked })} /></label>
        <span class="note">{tr('Changing it here unlinks this wall. The building values are in Settings.', 'التغيير من هنا يلغي ارتباط هذا الحائط. قيم المباني في الإعدادات.')}</span>
      </div>
    )
  }
  if (tool === 'rotate') {
    const offset = rotateStep / 100
    const degrees = (Math.atan2(offset, Math.max(wall.length, 0.01)) * 180) / Math.PI
    const pivot = pivotLeft === (info.leftEnd === 'start') ? 'start' : 'end'
    const corner = info.corners.find((c) => c.end !== pivot) ?? info.corners[0]
    const angle = corner ? tr(`Angle with ${corner.wall}: ${corner.degrees.toFixed(1)}°`, `الزاوية مع ${corner.wall}: ${corner.degrees.toFixed(1)}°`)
      : Math.abs(info.skew) < 0.05 ? tr('Square with the plan', 'مستقيم مع المخطط')
        : tr(`${Math.abs(info.skew).toFixed(1)}° off the plan`, `مائل ${Math.abs(info.skew).toFixed(1)}° عن المخطط`)
    const turn = (sign: number) => perform({ kind: 'rotate', end: pivotLeft ? 'left' : 'right', value: sign * offset, followers, snap })
    return (
      <div class="panel">
        <Segmented ltr value={pivotLeft ? 'l' : 'r'} onChange={(v) => setPivotLeft(v === 'l')} options={[['l', tr('Left end', 'الطرف الأيسر')], ['r', tr('Right end', 'الطرف الأيمن')]]} />
        <div class="hrow nowrap"><span class="note">{tr('Step', 'الخطوة')}</span><input class="grow" type="range" min={1} max={50} step={1} value={rotateStep} onInput={(e) => setRotateStep(Number(e.currentTarget.value))} /><b class="num">{tr(`${rotateStep} cm`, `${rotateStep} سم`)}</b></div>
        <div class="hrow nowrap" dir="ltr">
          <RepeatButton class="wide-rep" label={'↺ ' + tr('Left', 'لليسار')} onPress={() => turn(1)} />
          <RepeatButton class="wide-rep" label={'↻ ' + tr('Right', 'لليمين')} onPress={() => turn(-1)} />
        </div>
        <div class="hrow">{chip(tr('Snap to angles', 'التقاط الزوايا'), 'target', snap, setSnap)}{chip(tr('Joined walls follow', 'الحوائط المتصلة تتبعه'), 'link', followers, setFollowers)}</div>
        <span class="note num">{angle} · {tr(`one step ≈ ${degrees.toFixed(2)}°`, `الخطوة ≈ ${degrees.toFixed(2)}°`)}</span>
      </div>
    )
  }
  return null
}

/** The wall's values typed in */
export function WallSheet({ session, wall, close, onDeleted }: { session: Session; wall: Wall; close: () => void; onDeleted: () => void }) {
  const info = wallInfo(wall.id)
  const building = settings.value.building
  const [length, setLength] = useState(wall.length)
  const [thickness, setThickness] = useState(wall.thickness)
  const [height, setHeight] = useState(wall.height)
  const [left, setLeft] = useState(false)
  const [thickLinked, setThickLinked] = useState(info.followsThickness)
  const [heightLinked, setHeightLinked] = useState(info.followsHeight)
  const [followers, setFollowers] = usePref('wallTools.followers', true)
  const plan = session.plan
  const openings = plan.openings.filter((o) => o.wallId === wall.id).length
  const items = session.design.items.filter((i) => i.wallId === wall.id).length
  const neighbourAt = (l: boolean) => info.neighbours[l === (info.leftEnd === 'start') ? 'start' : 'end']
  const endTitle = (l: boolean) => {
    const side = l ? tr('Left end', 'الطرف الأيسر') : tr('Right end', 'الطرف الأيمن')
    const n = neighbourAt(l)
    return n ? `${side} · ${n}` : side
  }
  const sides = tr(' Left and right as you stand in the room facing the wall.', ' اليسار واليمين وأنت واقف في الغرفة ووجهك للحائط.')
  const footer = (!followers
    ? tr('Only this wall changes; the wall at that end stays where it is.', 'يتغير هذا الحائط وحده، والحائط عند الطرف يبقى مكانه.')
    : neighbourAt(left)
      ? tr(`Wall ${neighbourAt(left)} at that end moves with it, so the room stays closed. Doors, windows and elements keep their place.`, `الحائط ${neighbourAt(left)} عند هذا الطرف يتحرك معه فتبقى الغرفة مغلقة، والأبواب والشبابيك والعناصر تبقى في مكانها.`)
      : tr('That end is free, so only this wall changes.', 'هذا الطرف حر، فيتغير هذا الحائط وحده.')) + sides

  const save = () => {
    const ops: Record<string, unknown>[] = []
    if (thickLinked !== info.followsThickness) ops.push({ kind: 'linkThickness', linked: thickLinked })
    if (!thickLinked && Math.abs(thickness - wall.thickness) >= 0.001) ops.push({ kind: 'thickness', value: thickness })
    if (heightLinked !== info.followsHeight) ops.push({ kind: 'linkHeight', linked: heightLinked })
    if (!heightLinked && Math.abs(height - wall.height) >= 0.001) ops.push({ kind: 'height', value: height })
    if (Math.abs(length - wall.length) >= 0.001 && length > 0) ops.push({ kind: 'extend', end: left ? 'left' : 'right', value: length - wall.length, followers })
    const before = session.snapshot()
    const ok = attempt(() => {
      ops.forEach((op, i) => session.call('wall.op', { id: wall.id, ...op }, i === 0))
      return true
    })
    if (ok) close()
    else session.restore(before)
  }
  const remove = async () => {
    const yes = await confirmDelete(tr(`Delete wall ${wall.id}?`, `حذف الحائط ${wall.id}؟`),
      tr(`Doors and windows on it: ${openings} · elements on it: ${items}. They are deleted with it; Undo brings everything back.`, `الأبواب والشبابيك عليه: ${openings} · العناصر عليه: ${items}. ستُحذف معه، وزر التراجع يرجّع كل شيء.`))
    if (!yes) return
    if (attempt(() => (session.call('wall.delete', { id: wall.id }), true))) {
      close()
      onDeleted()
    }
  }
  return (
    <Sheet title={tr(`Wall ${wall.id}`, `الحائط ${wall.id}`)} close={close} left={cancelButton(close)} right={saveButton(save)}>
      <Section title={tr('Length', 'الطول')} footer={footer}>
        <MmRow label={tr('Length', 'الطول')} value={length} onChange={setLength} />
        <div class="pad"><Segmented ltr value={left ? 'l' : 'r'} onChange={(v) => setLeft(v === 'l')} options={[['l', endTitle(true)], ['r', endTitle(false)]]} /></div>
        <Toggle label={tr('Joined walls move with it', 'الحوائط المتصلة تتحرك معه')} value={followers} onChange={setFollowers} />
        {wall.measuredLength !== undefined && <Row icon="ruler" label={tr(`Use the measured length (${mm(wall.measuredLength)})`, `استخدم الطول المقاس (${mm(wall.measuredLength)})`)} onClick={() => setLength(wall.measuredLength!)} />}
      </Section>
      <Section footer={tr('A linked value follows Settings › Building; untick it to give this wall its own. The thickness is drawn outward from the room side of the wall.', 'القيمة المرتبطة تتبع الإعدادات › المباني؛ أزل العلامة ليأخذ هذا الحائط قيمته الخاصة. السُمك يُرسم للخارج من وجه الحائط ناحية الغرفة.')}>
        <MmRow label={tr('Thickness', 'السُمك')} value={thickness} disabled={thickLinked} onChange={setThickness} />
        <Toggle label={tr(`Linked to building settings (${mm(building.wallThickness)} mm)`, `مرتبط بإعدادات المباني (${mm(building.wallThickness)} مم)`)} value={thickLinked} onChange={(v) => { setThickLinked(v); if (v) setThickness(building.wallThickness) }} />
        <MmRow label={tr('Height', 'الارتفاع')} value={height} disabled={heightLinked} onChange={setHeight} />
        <Toggle label={tr(`Linked to building settings (${mm(building.wallHeight)} mm)`, `مرتبط بإعدادات المباني (${mm(building.wallHeight)} مم)`)} value={heightLinked} onChange={(v) => { setHeightLinked(v); if (v) setHeight(building.wallHeight) }} />
      </Section>
      <Section>
        <Row label={tr('Rooms', 'الغرف')} detail={wall.roomIds.map((id) => plan.rooms.find((r) => r.id === id)?.name).filter(Boolean).join(' / ')} />
        <Row label={tr('Doors and windows', 'الأبواب والشبابيك')} detail={openings} />
        <Row label={tr('Elements on it', 'العناصر عليه')} detail={items} />
      </Section>
      <Section><Row label={tr('Delete this wall', 'احذف هذا الحائط')} danger onClick={() => void remove()} /></Section>
    </Sheet>
  )
}

/** The length measured with a tape */
export function MeasuredSheet({ session, wall, close }: { session: Session; wall: Wall; close: () => void }) {
  const [value, setValue] = useState(wall.measuredLength ?? 0)
  const save = (v?: number) => {
    session.edit((d) => {
      const w = d.plan.walls.find((x) => x.id === wall.id)
      if (!w) return
      if (v) w.measuredLength = v
      else delete w.measuredLength
    })
    close()
  }
  return (
    <Sheet title={L('Enter measured length')} close={close} left={cancelButton(close)} right={saveButton(() => save(value), value <= 0)}>
      <Section footer={L('The wall length you measured with a tape. The model doesn’t change; both values are exported and AI is told to prefer the measured one.')}>
        <div class="row"><span class="rowlabel">{L('In mm, e.g. 4180')}</span><NumberField value={Math.round(value * 1000)} min={0} onChange={(v) => setValue(v / 1000)} /><span class="unit">{unit.mm}</span></div>
      </Section>
      {wall.measuredLength !== undefined && <Section><Row label={L('Clear measured value')} danger onClick={() => save()} /></Section>}
    </Sheet>
  )
}
