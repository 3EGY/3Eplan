// A project: its overview; the survey is in survey.tsx
import type { ComponentChildren } from 'preact'
import { useEffect, useState } from 'preact/hooks'
import { call, catalog, itemType } from './core'
import { openExport } from './exports'
import { openSettings, scanMessage } from './home'
import { shareProjectFile } from './importing'
import { area, L, tr, unit } from './i18n'
import { tradeIcon } from './icons'
import type { Plan } from './model'
import { totalArea } from './model'
import { PhotoGallery } from './photos'
import { RoomSheet } from './rooms'
import type { Session } from './state'
import { go } from './state'
import * as store from './store'
import type { SurveyMode } from './survey'
import { Survey } from './survey'
import { openTakeoff } from './takeoff'
import { ask, askText, attempt, forwardIcon, Icon, IconButton, message, NavBar, openMenu, openSheet, Section, Segmented, toast } from './ui'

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

/** Stairs the scanner saw become stairs of the plan, which can be edited */
function findStairs(s: Session) {
  if (!s.design.items.some((i) => i.typeId === 'fu.stairs' && i.source === 'scan') && !s.plan.fixtures.some((f) => f.category === 'stairs')) return
  const found = attempt(() => s.call<{ found: number }>('stairs.find', undefined, false))?.found ?? 0
  if (found) toast(tr(`Stairs recognised: ${found}`, `تم التعرف على الدرج: ${found}`))
}

/** Opens the editor of a trade */
export const openTrade = (s: Session, trade: string) => go(`/p/${s.project.id}/trades/${trade}`)

export function ProjectScreen({ session: s }: { session: Session }) {
  s.rev.value
  const [tab, setTab] = useState<'overview' | 'survey'>('overview')
  const [start, setStart] = useState<SurveyMode>('model')
  const [backup, setBackup] = useState(false)
  useEffect(() => { void store.getValue(backupKey(s.project.id)).then((v) => setBackup(!!v)) }, [s, s.rev.value])
  useEffect(() => findStairs(s), [s])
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
        <Segmented value={tab} onChange={(t) => { setStart('model'); setTab(t) }} options={[
          ['overview', L('Workspace.overview')], ['survey', L('Workspace.survey')],
        ]} />
      </div>
      {tab === 'overview' ? <Overview s={s} survey={(mode) => { setStart(mode); setTab('survey') }} /> : <Survey s={s} start={start} />}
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

function Overview({ s, survey }: { s: Session; survey: (mode: SurveyMode) => void }) {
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
          <Wide icon="cube" color="#0a7aff" title={L('Workspace.survey')} detail={L('Workspace.survey.help')} onClick={() => survey('model')} />
          <Wide icon="light" color="#f5a300" title={tr('Realistic lighting', 'الإضاءة الواقعية')} detail={tr('Lamps and their switches, the time of day, light in lux, and IES files', 'اللمبات ومفاتيحها، ووقت اليوم، وشدة الإضاءة باللوكس، وملفات IES')} onClick={() => survey('light')} />
          <Wide icon="image" color="#5856d6" title={L('Workspace.photos')} detail={L('Workspace.photos.help')} onClick={() => openSheet((c) => <PhotoGallery session={s} close={c} />)} />
        </div></section>
      </div>
    </div>
  )
}
