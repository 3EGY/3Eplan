// A project: overview, and the survey (3D model and floor plan)
import type { ComponentChildren } from 'preact'
import { lazy, Suspense } from 'preact/compat'
import { useEffect, useState } from 'preact/hooks'
import { call, catalog, itemType } from './core'
import { openExport } from './exports'
import { openSettings, scanMessage } from './home'
import { shareProjectFile } from './importing'
import { area, columnTitle, L, mm, openingTitle, parseNumber, tr, unit } from './i18n'
import { tradeIcon } from './icons'
import { AnnotationSheet, ColumnSheet, MeasuredSheet, newOpening, OpeningSheet, wallInfo, WallSheet, WallToolPanel, wallTools } from './inspectors'
import type { WallTool } from './inspectors'
import type { Annotation, Column, Opening, Plan, Vec2, Vec3, Wall } from './model'
import { add, dot, mul, sub, totalArea, uuid, now, wallDirection } from './model'
import { openSitePhoto, PhotoGallery } from './photos'
import { hitPlan, PlanView, zoomPlan } from './plan2d'
import { RoomSheet } from './rooms'
import type { Session } from './state'
import { go } from './state'
import * as store from './store'
import { openTakeoff } from './takeoff'
import { ask, askText, attempt, cls, forwardIcon, Icon, IconButton, message, NavBar, openMenu, openSheet, RepeatButton, Section, Segmented, toast } from './ui'
import type { ModelHit, ModelOptions } from './view3d'

const ModelView = lazy(() => import('./view3d').then((m) => ({ default: m.ModelView })))

const backupKey = (id: string) => `cleanup/${id}`

async function cleanUpWalls(s: Session) {
  if (!(await store.getValue(backupKey(s.project.id)))) await store.putValue(backupKey(s.project.id), structuredClone(s.plan))
  const r = attempt(() => s.call<{ snapped: number; merged: number; removed: number; columns: number }>('plan.cleanup'))
  if (r) void message(L('Walls cleaned up'), L('Straightened: %lld · merged: %lld · noise removed: %lld · columns found: %lld.', r.snapped, r.merged, r.removed, r.columns))
}

async function restoreWalls(s: Session) {
  const plan = await store.getValue<Plan>(backupKey(s.project.id))
  if (!plan) return
  const yes = await ask(L('Restore to before the first cleanup?'), L('Doors, windows, columns and notes changed after the cleanup will also be reverted.'),
    [{ label: L('Restore'), danger: true }, { label: L('Cancel'), cancel: true }])
  if (yes !== 0) return
  s.edit((d) => { d.plan = plan })
  attempt(() => s.call('reattach', undefined, false))
  await store.putValue(backupKey(s.project.id), undefined)
}

async function renameProject(s: Session) {
  const name = await askText(L('Rename floor plan'), s.project.name, L('Floor plan name'))
  if (name) s.edit((d) => { d.name = name }, { remember: false })
}

export const addRoom = (s: Session) => openSheet((close) => <RoomSheet project={s.project.id} close={close} />)

/** Opens the editor of a trade */
export const openTrade = (s: Session, trade: string) => go(`/p/${s.project.id}/trades/${trade}`)

export function ProjectScreen({ session: s }: { session: Session }) {
  s.rev.value
  const [tab, setTab] = useState<'overview' | 'survey'>('overview')
  const [backup, setBackup] = useState(false)
  useEffect(() => { void store.getValue(backupKey(s.project.id)).then((v) => setBackup(!!v)) }, [s, s.rev.value])
  return (
    <div class="page">
      <NavBar title={s.project.name} back={() => go('/')}
        right={<>
          <IconButton icon="layers" label={tr('Trades', 'التخصصات')} onClick={() => openTrade(s, 'electrical')} />
          <IconButton icon="more" label={L('Workspace.more')} onClick={(e) => openMenu(e, [
            { label: L('Rename floor plan'), icon: 'pencil', action: () => void renameProject(s) },
            { label: L('Site photos (%lld)', s.plan.sitePhotos.length), icon: 'image', action: () => openSheet((c) => <PhotoGallery session={s} close={c} />) },
            { label: L('Clean up walls'), icon: 'wand', action: () => void cleanUpWalls(s) },
            backup && { label: L('Restore original walls'), icon: 'undo', action: () => void restoreWalls(s) },
            { label: tr('Export center', 'مركز التصدير'), icon: 'share', action: () => openExport(s) },
            { label: tr('Share project file (.3EQTO)', 'مشاركة ملف المشروع (‎.3EQTO)'), icon: 'package', action: () => void shareProjectFile(s.project) },
            { label: tr('Add rooms', 'إضافة غرف'), icon: 'plusCircle', action: () => addRoom(s) },
          ])} />
        </>} />
      <div class="pagetabs">
        <Segmented value={tab} onChange={setTab} options={[
          ['overview', L('Workspace.overview')], ['survey', L('Workspace.survey')],
        ]} />
      </div>
      {tab === 'overview' ? <Overview s={s} survey={() => setTab('survey')} /> : <Survey s={s} />}
    </div>
  )
}

// MARK: - Overview

function Tile({ icon, color, title, detail, onClick }: { icon: string; color: string; title: string; detail: ComponentChildren; onClick: () => void }) {
  return (
    <button class="tile" onClick={onClick}>
      <span class="ic" style={{ background: `color-mix(in srgb, ${color} 15%, transparent)`, color }}><Icon name={icon} size={22} /></span>
      <div><b>{title}</b><small style={{ display: 'block' }}>{detail}</small></div>
    </button>
  )
}

function Wide({ icon, color, title, detail, onClick }: { icon: string; color: string; title: string; detail: string; onClick: () => void }) {
  return (
    <button class="row" onClick={onClick}>
      <span class="ic" style={{ background: color }}><Icon name={icon} size={22} /></span>
      <span class="rowlabel"><b>{title}</b><small>{detail}</small></span>
      <span class="chev"><Icon name={forwardIcon} size={17} /></span>
    </button>
  )
}

function Overview({ s, survey }: { s: Session; survey: () => void }) {
  const { plan, design } = s
  const warn = design.routes.length > 0 && call<{ warning: boolean }[]>('runs.info').some((r) => r.warning)
  const detail = (trade: string) => {
    if (trade === 'finishes') return tr(`${design.finishes.length} of ${plan.rooms.length} rooms`, `${design.finishes.length} من ${plan.rooms.length} غرف`)
    const items = design.items.filter((i) => itemType(i.typeId).trade === trade)
    if (!items.length) return tr('Not started', 'لم يبدأ')
    const existing = items.filter((i) => i.status === 'existing').length
    return tr(`${existing} existing · ${items.length - existing} proposed`, `${existing} قائم · ${items.length - existing} مقترح`)
  }
  const metrics: [string, string, string][] = [
    ['panel', String(plan.rooms.length), L('Workspace.rooms')],
    ['ruler', `${area(totalArea(plan))} ${unit.m2}`, L('Workspace.area')],
    ['layers', String(design.items.length), tr('Elements', 'العناصر')],
  ]
  return (
    <div class="scroll">
      <div class="column">
        <div class="metrics">{metrics.map(([icon, value, title]) => <div class="metric"><span style={{ color: 'var(--tint)' }}><Icon name={icon} size={17} /></span><b>{value}</b><small>{title}</small></div>)}</div>
        {plan.walls.length === 0 && (
          <Section>
            <div class="empty">
              <Icon name="ruler" size={40} stroke={1.5} />
              <b>{tr('No rooms yet', 'لا توجد غرف بعد')}</b>
              <p>{tr('Add a room by its sizes, or scan the place.', 'أضف غرفة بمقاساتها، أو امسح المكان.')}</p>
              <div class="hrow"><button class="btn primary" onClick={() => addRoom(s)}><Icon name="plus" size={18} />{tr('Add a room', 'إضافة غرفة')}</button><button class="btn" onClick={() => void scanMessage()}><Icon name="scan" size={18} />{L('Workspace.start.scan')}</button></div>
            </div>
          </Section>
        )}
        <div class="sectionhead"><b>{tr('Trades', 'التخصصات')}</b><button class="textbtn" onClick={openSettings}><Icon name="sliders" size={16} /> {tr('Settings', 'الإعدادات')}</button></div>
        <div class="tiles">
          {catalog.trades.map((t) => <Tile icon={tradeIcon[t.id] ?? 'box'} color={t.color ?? '#888'} title={t.title} detail={detail(t.id)} onClick={() => openTrade(s, t.id)} />)}
          <Tile icon="camera" color="#ff2d55" title={tr('Camera', 'بالكاميرا')} detail={tr('Needs a phone or a scanner', 'يحتاج هاتفًا أو جهاز مسح')} onClick={() => void scanMessage()} />
        </div>
        <section class="group"><div class="card wides">
          <Wide icon="share" color="#0a7aff" title={tr('Export center', 'مركز التصدير')} detail={tr('PDF and DXF with every layer · Excel · image · full package', 'PDF و DXF بكل الطبقات · Excel · صورة · الحزمة الكاملة')} onClick={() => openExport(s)} />
          <Wide icon="plus" color="#30a14e" title={tr('Add rooms', 'إضافة غرف')} detail={tr('By their sizes, or by scanning', 'بالمقاسات أو بالمسح')} onClick={() => addRoom(s)} />
        </div></section>
        {warn && <div class="warnbox"><Icon name="warning" size={20} />{tr('Some routes exceed your review limits', 'بعض المسارات تتجاوز حدود المراجعة')}</div>}
        <div class="sectionhead"><b>{L('Workspace.workflow')}</b></div>
        <section class="group"><div class="card wides">
          <Wide icon="list" color="#1ba3a3" title={tr('Quantities', 'الحصر')} detail={tr('Counts, lengths and areas of every trade, with Excel export', 'أعداد وأطوال ومساحات كل التخصصات مع تصدير Excel')} onClick={() => openTakeoff(s)} />
          <Wide icon="cube" color="#0a7aff" title={L('Workspace.survey')} detail={L('Workspace.survey.help')} onClick={survey} />
          <Wide icon="image" color="#5856d6" title={L('Workspace.photos')} detail={L('Workspace.photos.help')} onClick={() => openSheet((c) => <PhotoGallery session={s} close={c} />)} />
        </div></section>
      </div>
    </div>
  )
}

// MARK: - Survey

type Tool = 'inspect' | 'measure' | 'note'
interface Move { id: string; distance: number; origin: ReturnType<Session['snapshot']>; marked: boolean }

const moveText = (d: number) => {
  const c = Math.round(d * 100)
  return c === 0 ? tr('not moved', 'بدون تحريك') : c > 0 ? tr(`${c} cm outward`, `${c} سم للخارج`) : tr(`${-c} cm inward`, `${-c} سم للداخل`)
}

function Survey({ s }: { s: Session }) {
  const rev = s.rev.value
  const plan = s.plan
  const [mode, setMode] = useState<'model' | 'plan'>('model')
  const [room, setRoom] = useState<string | null>(null)
  const [tool, setTool] = useState<Tool>('inspect')
  const [layers, setLayers] = useState({ dimensions: true, ceiling: false, photos: false, items: true })
  const [wallId, setWallId] = useState<string | null>(null)
  const [wallPoint, setWallPoint] = useState<Vec2 | null>(null)
  const [wallTool, setWallTool] = useState<WallTool | null>(null)
  /** The wall's tools changed it (one undo step for the whole series) */
  const [touched, setTouched] = useState(false)
  const [editing, setEditing] = useState<{ opening?: string; column?: string }>({})
  const [pending, setPending] = useState<Vec3 | null>(null)
  const [placing, setPlacing] = useState<'column' | 'wall' | null>(null)
  const [wallStart, setWallStart] = useState<Vec2 | null>(null)
  const [move, setMove] = useState<Move | null>(null)
  const [drag, setDrag] = useState(0)
  const wall = wallId ? plan.walls.find((w) => w.id === wallId) : undefined
  const moving = move ? plan.walls.find((w) => w.id === move.id) : undefined

  useEffect(() => { if (wallId && !wall) setWallId(null) }, [rev])
  const chooseWall = (id: string | null, point?: Vec2 | null) => {
    setWallId(id)
    setWallPoint(point ?? null)
    setTouched(false)
    if (!id) setWallTool(null)
  }
  const openOpening = (o: Opening) => {
    setEditing({ opening: o.id })
    openSheet((c) => <OpeningSheet session={s} opening={o} close={c} />, () => setEditing({}))
  }
  const openColumn = (c: Column) => {
    setEditing({ column: c.id })
    openSheet((x) => <ColumnSheet session={s} column={c} close={x} />, () => setEditing({}))
  }
  const openAnnotation = (a: Annotation) => openSheet((c) => <AnnotationSheet session={s} annotation={a} close={c} />)
  const nextNumber = () => Math.max(0, ...plan.annotations.map((a) => a.number)) + 1
  const annotation = (kind: Annotation['kind'], position: Vec3, endPosition?: Vec3): Annotation => ({
    id: uuid(), number: nextNumber(), kind, text: '', position, ...(endPosition ? { endPosition, distance: Math.hypot(endPosition.x - position.x, endPosition.y - position.y, endPosition.z - position.z) } : {}),
    photos: [], createdAt: now(),
  })

  // Taps on the 3D model
  const tapModel = (h: ModelHit) => {
    if (h.kind === 'annotation') return void openAnnotation(plan.annotations.find((a) => a.id === h.id)!)
    if (h.kind === 'photo') return void openSitePhoto(s, plan.sitePhotos.find((p) => p.id === h.id)!)
    if (tool === 'inspect') {
      const column = h.kind === 'column' && plan.columns.find((c) => c.id === h.id)
      if (column) return openColumn(column)
      const opening = h.kind === 'opening' && plan.openings.find((o) => o.id === h.id)
      if (opening) return openOpening(opening)
      return chooseWall(h.kind === 'wall' && h.id && h.id !== wallId ? h.id : null, h.point)
    }
    if (!h.point) return
    if (tool === 'note') return void openAnnotation(annotation('note', h.point))
    if (!pending) return setPending(h.point)
    const a = annotation('measurement', pending, h.point)
    s.edit((d) => { d.plan.annotations.push(a) })
    setPending(null)
  }

  // Taps on the plan
  const tapPlan = (p: Vec2, _t: number, scale: number) => {
    if (move) return
    if (placing === 'wall') {
      if (!wallStart) return void attempt(() => setWallStart(call<Vec2>('wall.snap', p)))
      const start = wallStart
      attempt(() => {
        const end = call<Vec2>('wall.snap', { ...p, fromX: start.x, fromY: start.y })
        const { id } = s.call<{ id: string }>('wall.add', { ax: start.x, ay: start.y, bx: end.x, by: end.y })
        setPlacing(null)
        chooseWall(id)
        const length = mm(Math.hypot(end.x - start.x, end.y - start.y))
        toast(tr(`Wall ${id} added · ${length} mm`, `تمت إضافة الحائط ${id} · ${length} مم`))
      })
      return setWallStart(null)
    }
    const hit = hitPlan(plan, p, scale)
    if (placing === 'column' && (hit.kind === 'floor' || hit.kind === 'wall')) {
      setPlacing(null)
      return openColumn(call<Column>('column.new', p))
    }
    if (hit.kind === 'column') return openColumn(plan.columns.find((c) => c.id === hit.id)!)
    if (hit.kind === 'opening') return openOpening(plan.openings.find((o) => o.id === hit.id)!)
    chooseWall(hit.kind === 'wall' && hit.id !== wallId ? hit.id : null, p)
  }

  // Moving a wall: always worked out from the plan as it was
  const applyMove = (distance: number) => {
    if (!move) return
    const before = s.snapshot()
    if (!move.marked) s.mark()
    s.restore(move.origin)
    try {
      s.call('wall.op', { id: move.id, kind: 'move', value: distance }, false)
      setMove({ ...move, distance, marked: true })
    } catch (e) {
      s.restore(before)
      setMove({ ...move, marked: true })
      toast(e instanceof Error ? e.message : String(e), true)
    }
  }
  const startMove = (w: Wall) => {
    setMove({ id: w.id, distance: 0, origin: s.snapshot(), marked: false })
    setWallTool(null)
    setDrag(0)
  }
  const endMove = (keep: boolean) => {
    if (!move) return
    if (keep && Math.abs(move.distance) > 1e-6) toast(tr(`Wall ${move.id} moved ${moveText(move.distance)}`, `تم تحريك الحائط ${move.id} ${moveText(move.distance)}`))
    if (!keep && move.marked) s.undo()
    setMove(null)
    setDrag(0)
  }
  const perform = (op: Record<string, unknown>) => {
    if (!wallId) return
    if (attempt(() => (s.call('wall.op', { id: wallId, ...op }, !touched), true))) setTouched(true)
  }

  const guide: Vec2[] | undefined = moving && drag
    ? [add(moving.start, mul(moving.outward, drag)), add(moving.end, mul(moving.outward, drag))]
    : placing === 'wall' && wallStart ? [wallStart]
      : wall && wallTool === 'length' ? [wall.start, wall.end]
        : wall && wallTool === 'rotate' ? [pivotPoint(wall)] : undefined

  const hint = mode === 'plan'
    ? move ? null
      : placing === 'wall' ? (wallStart ? tr('Tap where it ends; it squares with the plan and stops on the wall it reaches', 'اضغط مكان نهايته؛ يستقيم مع المخطط ويقف عند الحائط الذي يصل إليه') : tr('Tap where the new wall starts (it snaps to wall ends)', 'اضغط مكان بداية الحائط الجديد (يلتصق بأطراف الحوائط)'))
        : placing === 'column' ? L('Tap to place a column; near a wall it snaps to the wall')
          : wall ? null : tr('Tap a wall to move, lengthen, thicken, raise or rotate it, or add a door or window; tap a door, window or column to edit it', 'اضغط على حائط لتحريكه أو تغيير طوله أو سُمكه أو ارتفاعه أو تدويره أو إضافة باب أو شباك؛ واضغط على باب أو شباك أو عمود لتعديله')
    : tool === 'measure' ? (pending ? L('Measure: tap the second point') : L('Measure: tap the first point'))
      : tool === 'note' ? L('Tap the model to add a note (photos optional)')
        : wall ? null : tr('Tap a wall to edit it: move, length, thickness, height, rotate. Tap a blue pin to see a note. Units: mm', 'اضغط على حائط لتعديله: تحريك، طول، سُمك، ارتفاع، تدوير. اضغط على الدبوس الأزرق لعرض الملاحظة. الوحدة: مم')

  const options: ModelOptions = { ...layers, room, wall: move?.id ?? wallId ?? undefined, pending }
  const rename = async (id: string, name: string) => {
    const next = await askText(L('Rename room'), name, L('Room name'))
    if (next) s.edit((d) => { const r = d.plan.rooms.find((x) => x.id === id); if (r) r.name = next })
  }
  const toolButton = (title: string, icon: string, on: boolean, act: (e: MouseEvent) => void, disabled = false) =>
    <button class={cls('toolbtn', on && 'on')} disabled={disabled} onClick={act as any}><Icon name={icon} size={21} /><span>{title}</span></button>
  const pickTool = (t: Tool) => { setTool(t); setPending(null); chooseWall(null) }

  return (
    <div class="work">
      <div class="surveyhead">
        <Segmented value={mode} onChange={(m) => { if (move) endMove(true); setMode(m); setPlacing(null); setWallStart(null) }} options={[['model', L('3D model')], ['plan', L('Floor plan')]]} />
        <div class="chips">
          <button class={cls('chip', 'small', !room && 'on')} onClick={() => setRoom(null)}>{L('All')}</button>
          {plan.rooms.map((r) => (
            <button class={cls('chip', 'small', room === r.id && 'on')} key={r.id} onClick={() => setRoom(room === r.id ? null : r.id)} onDblClick={() => void rename(r.id, r.name)}
              onContextMenu={(e) => { e.preventDefault(); openMenu(e as unknown as MouseEvent, [{ label: L('Rename'), icon: 'pencil', action: () => void rename(r.id, r.name) }]) }}>
              {r.name} <span dir="ltr">{area(r.area)} m²</span>
            </button>
          ))}
          <button class="chip small" onClick={() => addRoom(s)}><Icon name="plus" size={15} />{tr('Room', 'غرفة')}</button>
        </div>
      </div>
      <div class="work split">
        <div class="main">
          <div class={cls('stage', mode === 'model' && 'model')}>
            {mode === 'model'
              ? <Suspense fallback={<div class="boot"><span class="spinner" /></div>}><ModelView session={s} rev={rev} options={options} onTap={tapModel} /></Suspense>
              : <PlanView session={s} rev={rev} resetKey={s.project.id}
                options={{ highlightRoom: room, selection: { wall: move?.id ?? wallId ?? undefined, ...editing }, trades: layers.items, draft: guide, draftColor: '#f08a00' }}
                events={{
                  onTap: tapPlan,
                  onDragStart: () => !!move,
                  onDrag: (p, from) => { if (moving) setDrag(Math.round(dot(sub(p, from), moving.outward) * 100) / 100) },
                  onDragEnd: () => { if (move && drag) applyMove(move.distance + drag); setDrag(0) },
                }} />}
            <div class="floating tr">
              {mode === 'model' && <>
                <IconButton icon="undo" label={L('Undo change')} disabled={!s.canUndo || !!move} onClick={() => { s.undo(); chooseWall(null); toast(tr('Undone', 'تم التراجع')) }} />
                <IconButton icon="redo" label={L('Redo change')} disabled={!s.canRedo || !!move} onClick={() => { s.redo(); chooseWall(null) }} />
              </>}
              {mode === 'plan' && <>
                <IconButton icon="zoomIn" label={L('Zoom in')} onClick={() => zoomPlan(1.35)} />
                <IconButton icon="zoomOut" label={L('Zoom out')} onClick={() => zoomPlan(1 / 1.35)} />
                <IconButton icon="fit" label={L('Reset zoom')} onClick={() => zoomPlan(0)} />
              </>}
            </div>
            {hint && mode === 'model' && <div class="bubble">{hint}</div>}
          </div>
          {hint && mode === 'plan' && <div class="hintbar">{hint}</div>}
          {mode === 'model' ? (
            <div class="toolbar bottom tools">
              {toolButton(L('Dimensions'), 'ruler', tool === 'inspect', () => pickTool('inspect'))}
              {toolButton(L('Measure'), 'length', tool === 'measure', () => pickTool('measure'))}
              {toolButton(L('Note'), 'note', tool === 'note', () => pickTool('note'))}
              {toolButton(L('Layers'), 'layers', false, (e) => openMenu(e, [
                { label: L('Dimension labels'), selected: layers.dimensions, action: () => setLayers({ ...layers, dimensions: !layers.dimensions }) },
                { label: L('Ceiling'), selected: layers.ceiling, action: () => setLayers({ ...layers, ceiling: !layers.ceiling }) },
                { label: L('Photo positions (%lld)', plan.sitePhotos.length), selected: layers.photos, action: () => setLayers({ ...layers, photos: !layers.photos }) },
                { label: tr(`Trade elements (${s.design.items.length})`, `عناصر التخصصات (${s.design.items.length})`), selected: layers.items, action: () => setLayers({ ...layers, items: !layers.items }) },
              ]))}
            </div>
          ) : (
            <div class="toolbar bottom tools">
              {toolButton(L('Add column'), 'square', placing === 'column', () => { setPlacing(placing === 'column' ? null : 'column'); chooseWall(null) }, !!move)}
              {toolButton(tr('Add wall', 'إضافة حائط'), 'spline', placing === 'wall', () => { setPlacing(placing === 'wall' ? null : 'wall'); setWallStart(null); chooseWall(null) }, !!move)}
              {toolButton(tr('Elements', 'العناصر'), layers.items ? 'eye' : 'eyeOff', false, () => setLayers({ ...layers, items: !layers.items }))}
              {toolButton(tr('Undo', 'تراجع'), 'undo', false, () => { s.undo(); chooseWall(null) }, !s.canUndo || !!move)}
              {toolButton(tr('Redo', 'إعادة'), 'redo', false, () => { s.redo(); chooseWall(null) }, !s.canRedo || !!move)}
            </div>
          )}
        </div>
        {move && moving
          ? <MoveCard wall={moving} distance={move.distance + drag} set={(d) => applyMove(d)} step={(d) => applyMove(move.distance + d)} end={endMove} canDrag={mode === 'plan'} />
          : wall && <WallCard s={s} wall={wall} tool={wallTool} setTool={setWallTool} point={wallPoint} touched={touched}
            move={() => startMove(wall)} perform={perform} close={() => chooseWall(null)}
            undo={() => { s.undo(); setTouched(false); toast(tr('Undone', 'تم التراجع')) }} openOpening={openOpening} openColumn={openColumn} />}
      </div>
    </div>
  )
}

/** The end a wall turns about */
function pivotPoint(w: Wall): Vec2 {
  const left = localStorage.getItem('wallTools.pivotLeft') !== 'false'
  const end = left === (wallInfo(w.id).leftEnd === 'start') ? 'start' : 'end'
  return w[end]
}

function WallCard({ s, wall, tool, setTool, point, touched, move, perform, close, undo, openOpening, openColumn }: {
  s: Session; wall: Wall; tool: WallTool | null; setTool: (t: WallTool | null) => void; point: Vec2 | null; touched: boolean
  move: () => void; perform: (op: Record<string, unknown>) => void; close: () => void; undo: () => void
  openOpening: (o: Opening) => void; openColumn: (c: Column) => void
}) {
  const plan = s.plan
  const info = wallInfo(wall.id)
  const along = point ? dot(sub(point, wall.start), wallDirection(wall)) : undefined
  const values: [string, number, boolean][] = [
    [tr('Length (mm)', 'الطول (مم)'), wall.length, false],
    [tr('Thickness', 'السُمك'), wall.thickness, info.followsThickness],
    [tr('Height', 'الارتفاع'), wall.height, info.followsHeight],
  ]
  return (
    <div class="dock">
      <div class="head">
        <div class="t"><b>{tr(`Wall ${wall.id}`, `الحائط ${wall.id}`)}</b><small>{wall.roomIds.map((id) => plan.rooms.find((r) => r.id === id)?.name).filter(Boolean).join(' / ')}</small></div>
        {touched && <IconButton icon="undo" label={tr('Undo these changes', 'تراجع عن هذه التغييرات')} onClick={undo} />}
        <IconButton icon="pencil" label={tr('Type the values', 'اكتب القيم')} onClick={() => openSheet((c) => <WallSheet session={s} wall={wall} close={c} onDeleted={close} />)} />
        <IconButton icon="close" label={L('Close')} onClick={close} />
      </div>
      <div class="hrow values">
        {values.map(([title, value, linked]) => <div><small>{title}</small><b class="num">{mm(value)} {linked && <Icon name="link" size={13} />}</b></div>)}
        {wall.isCurved && <small style={{ color: 'var(--orange)' }}>{tr('curved (approx.)', 'منحني (تقريبي)')}</small>}
      </div>
      <div class="walltools">
        {wallTools.map(([id, title, icon]) => <button class={tool === id ? 'on' : ''} onClick={() => (id === 'move' ? move() : setTool(tool === id ? null : id))}><Icon name={icon} size={19} />{title}</button>)}
      </div>
      {tool ? <WallToolPanel tool={tool} wall={wall} perform={perform} /> : (
        <>
          <div class="actions wrap">
            {plan.columns.filter((c) => c.wallIds.includes(wall.id)).map((c) => <button class="btn small" onClick={() => openColumn(c)}><Icon name="square" size={15} />{columnTitle(c)}</button>)}
            {plan.openings.filter((o) => o.wallId === wall.id).map((o) => <button class="btn small" onClick={() => openOpening(o)}>{openingTitle(o)} <span dir="ltr">{mm(o.width)}×{mm(o.height)}</span></button>)}
            <button class="btn small" onClick={() => openOpening(newOpening(s, wall, 'door', along))}><Icon name="plus" size={15} />{L('Add door')}</button>
            <button class="btn small" onClick={() => openOpening(newOpening(s, wall, 'window', along))}><Icon name="plus" size={15} />{L('Add window')}</button>
          </div>
          <div class="hrow">
            <span class={cls('grow', !wall.measuredLength && 'secondary')}>{wall.measuredLength ? L('Measured %@', mm(wall.measuredLength)) : L('No measured value yet')}</span>
            <button class="btn small" onClick={() => openSheet((c) => <MeasuredSheet session={s} wall={wall} close={c} />)}>{wall.measuredLength ? L('Edit measured value') : L('Add measured value')}</button>
          </div>
        </>
      )}
    </div>
  )
}

function MoveCard({ wall, distance, set, step, end, canDrag }: { wall: Wall; distance: number; set: (d: number) => void; step: (d: number) => void; end: (keep: boolean) => void; canDrag: boolean }) {
  const type = async () => {
    const t = await askText(tr('Distance from where it was (cm)', 'المسافة من مكانه الأصلي (سم)'), '', tr('cm, e.g. 12 or -5', 'سم، مثل 12 أو -5'), tr('Move', 'حرّك'))
    if (t === null) return
    const v = parseNumber(t.replace('−', '-'))
    if (v === null) toast(tr('Type a number of centimetres', 'اكتب عدد السنتيمترات'), true)
    else set(v / 100)
  }
  return (
    <div class="dock">
      <div class="head"><div class="t"><b>{tr(`Moving wall ${wall.id}`, `تحريك الحائط ${wall.id}`)}</b></div><b style={{ color: 'var(--orange)' }} class="num">{moveText(distance)}</b></div>
      <div class="hrow nowrap" dir="ltr">{[-10, -1, 1, 10].map((c) => <RepeatButton class="wide-rep" label={c > 0 ? `+${c}` : `${c}`} onPress={() => step(c / 100)} />)}</div>
      <span class="note">{canDrag
        ? tr('cm: − inward, + outward. Or drag on the plan. Joined walls stretch with it.', 'بالسنتيمتر: − للداخل و+ للخارج، أو اسحب على المخطط. الحوائط المتصلة تتمدد معه.')
        : tr('cm: − inward, + outward. Joined walls stretch with it.', 'بالسنتيمتر: − للداخل و+ للخارج. الحوائط المتصلة تتمدد معه.')}</span>
      <div class="hrow">
        <button class="btn small" onClick={() => void type()}>{tr('Type distance', 'اكتب المسافة')}</button>
        <span class="grow" />
        <button class="btn small" onClick={() => end(false)}>{tr('Cancel', 'إلغاء')}</button>
        <button class="btn small primary" onClick={() => end(true)}>{tr('Done', 'تم')}</button>
      </div>
    </div>
  )
}

