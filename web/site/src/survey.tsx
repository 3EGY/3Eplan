// The survey of a project: its 3D model and floor plan, its layers, and controls for every element in it
import { lazy, Suspense } from 'preact/compat'
import { useEffect, useMemo, useState } from 'preact/hooks'
import { call, catalog, itemType } from './core'
import { area, columnTitle, L, mm, openingTitle, parseNumber, tr } from './i18n'
import { AnnotationSheet, ColumnSheet, MeasuredSheet, newOpening, OpeningSheet, wallInfo, WallSheet, WallToolPanel, wallTools } from './inspectors'
import type { WallTool } from './inspectors'
import type { Annotation, Column, Opening, Shape, Stair, SurveyLayer, SurveyMember, Vec2, Vec3, Wall } from './model'
import { add, dot, mul, planLayer, pointInPolygon, sub, uuid, now, v2, wallDirection } from './model'
import { openSitePhoto } from './photos'
import { fixtureCorners, hitPlan, PlanView, zoomPlan } from './plan2d'
import { addRoom, openTrade } from './project'
import { shapeBounds } from './shapes'
import { movedStair, StairPanel, stairTitle } from './stairs'
import type { Session } from './state'
import type { Picked } from './surveycards'
import { LayersPanel, ObjectCard, RoomCard, RouteCard } from './surveycards'
import { hitItem, ItemCard } from './trades'
import { askText, attempt, cls, Icon, IconButton, message, openMenu, openSheet, RepeatButton, Segmented, toast } from './ui'
import type { ModelHit, ModelOptions } from './view3d'

const ModelView = lazy(() => import('./view3d').then((m) => ({ default: m.ModelView })))
const Lighting = lazy(() => import('./lighting').then((m) => ({ default: m.Lighting })))

type Tool = 'inspect' | 'measure' | 'note'
interface Move { id: string; distance: number; origin: ReturnType<Session['snapshot']>; marked: boolean }

const moveText = (d: number) => {
  const c = Math.round(d * 100)
  return c === 0 ? tr('not moved', 'بدون تحريك') : c > 0 ? tr(`${c} cm outward`, `${c} سم للخارج`) : tr(`${-c} cm inward`, `${-c} سم للداخل`)
}

/** Layers hidden in this project's survey, kept in the browser */
function useHidden(project: string): [Set<string>, (h: Set<string>) => void] {
  const key = `survey.hidden/${project}`
  const [hidden, set] = useState(() => {
    try {
      return new Set<string>(JSON.parse(localStorage.getItem(key) ?? ''))
    } catch {
      return new Set([planLayer.ceiling, planLayer.photo])
    }
  })
  return [hidden, (h) => {
    localStorage.setItem(key, JSON.stringify([...h]))
    set(h)
  }]
}

/** Middle of a stair on the plan */
function stairCenter(id: string): Vec2 | null {
  const shapes = call<{ id: string; shapes: Shape[] }[]>('stairs.shapes').find((x) => x.id === id)?.shapes.filter((x) => x[0] === 'p' && x[1])
  const b = shapes && shapeBounds(shapes)
  return b ? v2((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2) : null
}

/** Something that goes where the plan is tapped next */
interface Carry { kind: 'item' | 'copy' | 'stair'; id: string }

export type SurveyMode = 'model' | 'plan' | 'light'

export function Survey({ s, start = 'model' }: { s: Session; start?: SurveyMode }) {
  const rev = s.rev.value
  const plan = s.plan
  const [mode, setMode] = useState<SurveyMode>(start)
  const [room, setRoom] = useState<string | null>(null)
  const [tool, setTool] = useState<Tool>('inspect')
  const [hidden, setHidden] = useHidden(s.project.id)
  const [layersOpen, setLayersOpen] = useState(false)
  const layers = useMemo(() => attempt(() => call<SurveyLayer[]>('survey.layers')) ?? [], [s, rev])
  const onTrade = (m: SurveyMember) => m.kind === 'item' || m.kind === 'route'
  const tradeLayers = layers.filter((l) => l.members.some(onTrade)).map((l) => l.id)
  /** Elements and runs on hidden layers */
  const hiddenIds = useMemo(() => new Set(layers.filter((l) => hidden.has(l.id)).flatMap((l) => l.members.filter(onTrade).map((m) => m.id))), [layers, hidden])
  const show = (ids: string[], on: boolean) => {
    const next = new Set(hidden)
    for (const id of ids) {
      if (on) next.delete(id)
      else next.add(id)
    }
    setHidden(next)
  }
  const [picked, setPicked] = useState<Picked | null>(null)
  const [carry, setCarry] = useState<Carry | null>(null)
  const [wallId, setWallId] = useState<string | null>(null)
  const [wallPoint, setWallPoint] = useState<Vec2 | null>(null)
  const [wallTool, setWallTool] = useState<WallTool | null>(null)
  /** The wall's tools changed it (one undo step for the whole series) */
  const [touched, setTouched] = useState(false)
  const [editing, setEditing] = useState<{ opening?: string; column?: string }>({})
  const [pending, setPending] = useState<Vec3 | null>(null)
  const [placing, setPlacing] = useState<'column' | 'wall' | 'stair' | null>(null)
  const [wallStart, setWallStart] = useState<Vec2 | null>(null)
  const [move, setMove] = useState<Move | null>(null)
  const [drag, setDrag] = useState(0)
  const wall = wallId ? plan.walls.find((w) => w.id === wallId) : undefined
  const moving = move ? plan.walls.find((w) => w.id === move.id) : undefined

  const chosen = {
    item: picked?.kind === 'item' ? s.design.items.find((i) => i.id === picked.id) : undefined,
    route: picked?.kind === 'route' ? s.design.routes.find((r) => r.id === picked.id) : undefined,
    stair: picked?.kind === 'stair' ? plan.stairs?.find((x) => x.id === picked.id) : undefined,
    room: picked?.kind === 'room' ? plan.rooms.find((r) => r.id === picked.id) : undefined,
    object: picked?.kind === 'object' ? plan.fixtures.find((f) => f.id === picked.id) : undefined,
  }

  useEffect(() => { if (wallId && !wall) setWallId(null) }, [rev])
  const pick = (p: Picked | null) => {
    chooseWall(null)
    setPicked(p && picked?.kind === p.kind && picked.id === p.id ? null : p)
  }
  const chooseWall = (id: string | null, point?: Vec2 | null) => {
    setPicked(null)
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

  /** Opens what can be done with an element */
  const openMember = (m: SurveyMember) => {
    switch (m.kind) {
      case 'wall': return chooseWall(m.id)
      case 'opening': return openOpening(plan.openings.find((o) => o.id === m.id)!)
      case 'column': return openColumn(plan.columns.find((c) => c.id === m.id)!)
      case 'note': return void openAnnotation(plan.annotations.find((a) => a.id === m.id)!)
      case 'photo': return void openSitePhoto(s, plan.sitePhotos.find((p) => p.id === m.id)!)
      default: return pick({ kind: m.kind, id: m.id })
    }
  }

  // Moving and copying: the next tap on the plan says where
  const startCarry = (c: Carry) => {
    setMode('plan')
    setPlacing(null)
    setCarry(c)
  }
  const changeStairs = (change: (list: Stair[]) => Stair[]) => s.edit((d) => { d.plan.stairs = change(d.plan.stairs ?? []) })
  const drop = (p: Vec2, tolerance: number) => {
    if (!carry) return
    const at = { x: p.x, y: p.y, tolerance, grid: 0 }
    if (carry.kind === 'copy') {
      const codes = attempt(() => s.call<string[]>('item.copy', { id: carry.id, ...at }))?.join(' + ')
      if (codes) toast(tr(`Copied: ${codes}`, `تم النسخ: ${codes}`))
      return
    }
    const done = attempt(() => {
      if (carry.kind === 'item') s.call('item.move', { id: carry.id, ...at })
      else {
        const c = stairCenter(carry.id)
        if (c) changeStairs((list) => list.map((x) => (x.id === carry.id ? movedStair(x, sub(p, c)) : x)))
      }
      return true
    })
    if (!done) return
    setCarry(null)
    toast(tr('Moved', 'تم النقل'))
  }
  const recogniseStairs = () => {
    const found = attempt(() => s.call<{ found: number }>('stairs.find'))?.found ?? 0
    if (found) toast(tr(`Stairs recognised: ${found}`, `تم التعرف على الدرج: ${found}`))
    else {
      void message(tr('No more stairs found', 'لا يوجد درج آخر'),
        tr('The scan of this project has no other stairs. To add stairs by hand, choose “Stairs” and tap where they go on the plan.', 'لا يوجد في مسح هذا المشروع درج آخر. لإضافة درج يدويًا اختر «درج» ثم اضغط على مكانه في المخطط.'))
    }
  }

  // Taps on the 3D model
  const tapModel = (h: ModelHit) => {
    if (h.kind === 'annotation') return void openAnnotation(plan.annotations.find((a) => a.id === h.id)!)
    if (h.kind === 'photo') return void openSitePhoto(s, plan.sitePhotos.find((p) => p.id === h.id)!)
    if (tool === 'inspect') {
      const column = h.kind === 'column' && plan.columns.find((c) => c.id === h.id)
      if (column) return openColumn(column)
      const opening = h.kind === 'opening' && plan.openings.find((o) => o.id === h.id)
      if (opening) return openOpening(opening)
      if (h.kind === 'wall') return chooseWall(h.id && h.id !== wallId ? h.id : null, h.point)
      const kinds: Partial<Record<ModelHit['kind'], Picked['kind']>> = { item: 'item', route: 'route', stair: 'stair', object: 'object', floor: 'room' }
      const kind = kinds[h.kind]
      return pick(kind && h.id ? { kind, id: h.id } : null)
    }
    if (!h.point) return
    if (tool === 'note') return void openAnnotation(annotation('note', h.point))
    if (!pending) return setPending(h.point)
    const a = annotation('measurement', pending, h.point)
    s.edit((d) => { d.plan.annotations.push(a) })
    setPending(null)
  }

  // Taps on the plan
  const tapPlan = (p: Vec2, tolerance: number, scale: number) => {
    if (move) return
    if (carry) return drop(p, tolerance)
    if (placing === 'stair') {
      setPlacing(null)
      const made = attempt(() => {
        const st = call<Stair>('stair.new', p)
        changeStairs((list) => [...list, st])
        return st
      })
      if (made) {
        pick({ kind: 'stair', id: made.id })
        toast(tr('Stairs added', 'تمت إضافة الدرج'))
      }
      return
    }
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
    const hit = hitPlan(plan, p, scale, hidden)
    if (placing === 'column' && (hit.kind === 'floor' || hit.kind === 'wall')) {
      setPlacing(null)
      return openColumn(call<Column>('column.new', p))
    }
    const near = Math.max(14 / scale, 0.06), close = (q: Vec2) => Math.hypot(q.x - p.x, q.y - p.y) <= near
    const note = !hidden.has(planLayer.note) && plan.annotations.find((a) => close(a.position) || (a.endPosition && close(a.endPosition)))
    if (note) return void openAnnotation(note)
    const photo = !hidden.has(planLayer.photo) && plan.sitePhotos.find((x) => close(x.cameraPosition))
    if (photo) return void openSitePhoto(s, photo)
    const items = s.design.items.filter((i) => !hiddenIds.has(i.id)), onFloor = (id: string) => itemType(id).mount === 'floor'
    const sign = hitItem(p, near, items.filter((i) => !onFloor(i.typeId)))
    if (sign) return pick({ kind: 'item', id: sign.id })
    if (hit.kind === 'column') return openColumn(plan.columns.find((c) => c.id === hit.id)!)
    if (hit.kind === 'opening') return openOpening(plan.openings.find((o) => o.id === hit.id)!)
    if (hit.kind === 'wall') return chooseWall(hit.id !== wallId ? hit.id : null, p)
    const run = runAt(p, near)
    if (run) return pick({ kind: 'route', id: run })
    const thing = hitItem(p, near, items.filter((i) => onFloor(i.typeId)))
    if (thing) return pick({ kind: 'item', id: thing.id })
    const stair = !hidden.has(planLayer.stair) && plan.stairs?.length ? call<{ stair?: string }>('hit', { x: p.x, y: p.y, tolerance: near }).stair : undefined
    if (stair) return pick({ kind: 'stair', id: stair })
    const object = !hidden.has(planLayer.object) && plan.fixtures.find((f) => pointInPolygon(p, fixtureCorners(f)))
    if (object) return pick({ kind: 'object', id: object.id })
    pick(hit.id ? { kind: 'room', id: hit.id } : null)
  }
  /** The run passing near a point */
  const runAt = (p: Vec2, tolerance: number): string | undefined => {
    if (!s.design.routes.length) return undefined
    for (const t of catalog.trades) {
      if (!t.layers?.length) continue
      const id = attempt(() => call<{ id?: string | null }>('run.hit', { x: p.x, y: p.y, tolerance, trade: t.id, layers: t.layers }))?.id
      if (id && !hiddenIds.has(id)) return id
    }
    return undefined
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
          : placing === 'stair' ? tr('Tap where the stairs go', 'اضغط على مكان الدرج')
            : wall || picked || layersOpen ? null : tr('Tap anything to control it: a wall, a door, a window, a column, stairs, an element or a room', 'اضغط على أي عنصر للتحكم فيه: حائط أو باب أو شباك أو عمود أو درج أو عنصر أو غرفة')
    : tool === 'measure' ? (pending ? L('Measure: tap the second point') : L('Measure: tap the first point'))
      : tool === 'note' ? L('Tap the model to add a note (photos optional)')
        : wall || picked || layersOpen ? null : tr('Tap anything to control it: a wall, a door, a window, stairs, an element or a floor. Units: mm', 'اضغط على أي عنصر للتحكم فيه: حائط أو باب أو شباك أو درج أو عنصر أو أرضية غرفة. الوحدة: مم')

  const selected = editing.opening ? `opening:${editing.opening}` : editing.column ? `column:${editing.column}` : picked ? `${picked.kind}:${picked.id}` : undefined
  const options: ModelOptions = { hidden: [...hidden], room, wall: move?.id ?? wallId ?? undefined, selected, pending }
  const generalMenu = (e: MouseEvent) => {
    const row = (label: string, ids: string[], disabled = false) => {
      const on = ids.some((id) => !hidden.has(id))
      return { label, selected: on && !disabled, disabled, action: () => show(ids, !on) }
    }
    openMenu(e, [
      row(L('Dimension labels'), [planLayer.dimension]),
      row(tr('Room names and areas', 'أسماء الغرف ومساحاتها'), [planLayer.roomText]),
      row(tr('Notes and measurements', 'الملاحظات والقياسات'), [planLayer.note]),
      mode === 'model' && row(L('Ceiling'), [planLayer.ceiling]),
      row(L('Photo positions (%lld)', plan.sitePhotos.length), [planLayer.photo]),
      row(tr(`Trade elements (${s.design.items.length})`, `عناصر التخصصات (${s.design.items.length})`), tradeLayers, !tradeLayers.length),
      { label: tr('Show everything', 'إظهار كل شيء'), icon: 'eye', action: () => setHidden(new Set()) },
    ])
  }
  const addMenu = (e: MouseEvent) => {
    const place = (what: typeof placing) => { setPlacing(what); setWallStart(null); chooseWall(null) }
    openMenu(e, [
      { label: tr('Wall', 'حائط'), icon: 'spline', action: () => place('wall') },
      { label: tr('Column', 'عمود'), icon: 'square', action: () => place('column') },
      { label: tr('Stairs', 'درج'), icon: 'stairs', action: () => place('stair') },
      { label: tr('Recognise the stairs', 'التعرف على الدرج تلقائيًا'), icon: 'find', action: recogniseStairs },
      { label: tr('Room', 'غرفة'), icon: 'panel', action: () => addRoom(s) },
      { label: tr('Element of a trade', 'عنصر من التخصصات'), icon: 'zap', action: () => openTrade(s, 'electrical') },
    ])
  }
  const rename = async (id: string, name: string) => {
    const next = await askText(L('Rename room'), name, L('Room name'))
    if (next) s.edit((d) => { const r = d.plan.rooms.find((x) => x.id === id); if (r) r.name = next })
  }
  const toolButton = (title: string, icon: string, on: boolean, act: (e: MouseEvent) => void, disabled = false) =>
    <button class={cls('toolbtn', on && 'on')} disabled={disabled} onClick={act as any}><Icon name={icon} size={21} /><span>{title}</span></button>
  const toggleLayers = () => {
    chooseWall(null)
    setLayersOpen(!layersOpen || !!wall || !!picked)
  }
  const pickTool = (t: Tool) => { setTool(t); setPending(null); chooseWall(null) }

  return (
    <div class="work">
      <div class="surveyhead">
        <Segmented value={mode} onChange={(m) => { if (move) endMove(true); setMode(m); setPlacing(null); setCarry(null); setWallStart(null) }} options={[['model', L('3D model')], ['plan', L('Floor plan')], ['light', tr('Lighting', 'الإضاءة')]]} />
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
      {mode === 'light' ? (
        <Suspense fallback={<div class="work"><div class="boot"><span class="spinner" /></div></div>}>
          <Lighting s={s} room={room} openTrade={() => openTrade(s, 'electrical')} />
        </Suspense>
      ) : <div class="work split">
        <div class="main">
          <div class={cls('stage', mode === 'model' && 'model')}>
            {mode === 'model'
              ? <Suspense fallback={<div class="boot"><span class="spinner" /></div>}><ModelView session={s} rev={rev} options={options} onTap={tapModel} /></Suspense>
              : <PlanView session={s} rev={rev} resetKey={s.project.id}
                options={{
                  highlightRoom: chosen.room?.id ?? room, trades: true, hidden, hiddenIds, draft: guide, draftColor: '#f08a00',
                  selection: { wall: move?.id ?? wallId ?? undefined, ...editing, ...(picked && picked.kind !== 'room' ? { [picked.kind]: picked.id } : {}) },
                }}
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
          {carry && mode === 'plan' ? (
            <div class="hintbar busyhint">
              <Icon name={carry.kind === 'copy' ? 'copy' : 'move'} size={17} />
              <span class="grow">{carry.kind === 'copy' ? tr('Tap where each copy goes', 'اضغط مكان كل نسخة') : tr('Tap the new position', 'اضغط على المكان الجديد')}</span>
              <button class="textbtn" onClick={() => setCarry(null)}>{carry.kind === 'copy' ? tr('Done', 'تم') : tr('Cancel', 'إلغاء')}</button>
            </div>
          ) : hint && mode === 'plan' && <div class="hintbar">{hint}</div>}
          {mode === 'model' ? (
            <div class="toolbar bottom tools">
              {toolButton(L('Dimensions'), 'ruler', tool === 'inspect', () => pickTool('inspect'))}
              {toolButton(L('Measure'), 'length', tool === 'measure', () => pickTool('measure'))}
              {toolButton(L('Note'), 'note', tool === 'note', () => pickTool('note'))}
              {toolButton(tr('Display', 'العرض العام'), 'eye', false, generalMenu)}
              {toolButton(tr('Layers', 'الطبقات'), 'layers', layersOpen, () => toggleLayers())}
            </div>
          ) : (
            <div class="toolbar bottom tools">
              {toolButton(placing ? tr('Cancel', 'إلغاء') : tr('Add', 'إضافة'), placing ? 'close' : 'plusCircle', !!placing, (e) => { if (placing) { setPlacing(null); setWallStart(null) } else addMenu(e) }, !!move)}
              {toolButton(tr('Display', 'العرض العام'), 'eye', false, generalMenu)}
              {toolButton(tr('Layers', 'الطبقات'), 'layers', layersOpen, () => toggleLayers())}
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
        {!move && !wall && !carry && (
          chosen.item ? <ItemCard s={s} item={chosen.item} close={() => setPicked(null)} move={() => startCarry({ kind: 'item', id: chosen.item!.id })}
            copy={() => startCarry({ kind: 'copy', id: chosen.item!.id })} wall={() => chooseWall(chosen.item!.wallId!)} />
            : chosen.route ? <RouteCard s={s} route={chosen.route} close={() => setPicked(null)} />
              : chosen.stair ? (
                <div class="dock"><StairPanel key={chosen.stair.id} stair={chosen.stair} close={() => setPicked(null)} onMove={() => startCarry({ kind: 'stair', id: chosen.stair!.id })}
                  onChange={(x) => attempt(() => changeStairs((list) => list.map((y) => (y.id === x.id ? x : y))))}
                  onDelete={() => { const st = chosen.stair!; changeStairs((list) => list.filter((y) => y.id !== st.id)); setPicked(null); toast(tr(`${stairTitle(st)} deleted`, `تم حذف ${stairTitle(st)}`)) }} /></div>
              ) : chosen.room ? <RoomCard key={chosen.room.id} s={s} room={chosen.room} alone={room === chosen.room.id} onAlone={() => setRoom(room === chosen.room!.id ? null : chosen.room!.id)} close={() => setPicked(null)} />
                : chosen.object ? <ObjectCard s={s} object={chosen.object} close={() => setPicked(null)} />
                  : layersOpen && <LayersPanel layers={layers} hidden={hidden} onChange={setHidden} open={openMember} close={() => setLayersOpen(false)} />
        )}
      </div>}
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

