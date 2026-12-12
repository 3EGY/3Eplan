import { signal } from '@preact/signals'
import { useEffect, useRef, useState } from 'preact/hooks'
import { call } from './core'
import { area, dateText, isArabic, L, setLanguage, tr } from './i18n'
import { pickDrawing, pickProjectFile, removeProject, shareProjectFile } from './importing'
import type { Project } from './model'
import { totalArea } from './model'
import { Onboarding } from './onboarding'
import { RoomSheet } from './rooms'
import { SettingsSheet } from './settings'
import { addProject, drawings, go, projects, refresh, route, session } from './state'
import type { LitModel } from './litturn'
import * as store from './store'
import { confirmDelete, Empty, Icon, IconButton, message, NavBar, openMenu, openSheet, Section, Sheet } from './ui'

/** Pictures of the projects' models and of the drawings */
export const thumbs = signal<Record<string, string>>({})
/** The latest project's model, lit, shown turning */
const latestModel = signal<LitModel | null>(null)
let making = false
/** Something changed while pictures were being made */
let again = false

async function makeThumbs(list: Project[]) {
  again = making
  if (making) return
  making = true
  try {
    const first = list[0]
    const m = latestModel.value
    if (first?.plan.walls.length && !session.value && !route.value[0] && !(m?.id === first.id && m.at === first.updatedAt && m.done)) {
      const lit = await import('./litturn')
      const saved = await lit.kept(first)
      if (saved) latestModel.value = saved
      else {
        try {
          await lit.bake(first, (x) => { latestModel.value = x }, () => !!route.value[0] || !!session.value)
        } catch (e) {
          console.warn('lit model', e)
          if (!route.value[0] && !session.value) latestModel.value = lit.unlit(first)
        }
      }
    }
    for (const p of list) {
      if (route.value[0]) return
      const saved = await store.getValue<{ at: string; url: string }>(`thumb/${p.id}`)
      if (saved?.at === p.updatedAt) {
        if (thumbs.value[p.id] !== saved.url) thumbs.value = { ...thumbs.value, [p.id]: saved.url }
        continue
      }
      if (!p.plan.walls.length || session.value) continue
      const { snapshot } = await import('./view3d')
      if (route.value[0] || session.value) return
      call('project.open', { project: p })
      const url = await snapshot(480, 360)
      thumbs.value = { ...thumbs.value, [p.id]: url }
      await store.putValue(`thumb/${p.id}`, { at: p.updatedAt, url })
    }
  } catch (e) {
    console.warn('thumbnails', e)
  }
  for (const d of drawings.value) {
    if (route.value[0]) break
    try {
      await drawingThumb(d)
    } catch (e) {
      console.warn('drawing thumbnail', e)
    }
  }
  making = false
  if (again && !route.value[0]) void makeThumbs(projects.value)
}

/** The drawing's lines, over its picture when it was made from one */
async function drawingThumb(d: store.StoredDrawing) {
  const saved = await store.getValue<{ at: string; url: string }>(`thumb/${d.id}`)
  if (saved?.at === d.updatedAt) {
    if (thumbs.value[d.id] !== saved.url) thumbs.value = { ...thumbs.value, [d.id]: saved.url }
    return
  }
  const { pictureOf } = await import('./cad')
  const under = d.underlay ? await createImageBitmap(d.underlay).catch(() => null) : null
  if (route.value[0]) return
  const url = pictureOf(d.drawing, 172, 128, under)
  under?.close()
  thumbs.value = { ...thumbs.value, [d.id]: url }
  await store.putValue(`thumb/${d.id}`, { at: d.updatedAt, url })
}

/** Scanning needs a phone or a scanner; on the web the choice is there and says so */
export const scanMessage = () =>
  message(tr('Connect a phone or a scanner', 'قم بتوصيل الهاتف أو جهاز المسح'),
    tr('Scanning with the camera is done by the phone app. Scan there, share the project file (.3EQTO), and open it here. Connecting a phone or a scanner directly comes in a later version.',
      'المسح بالكاميرا يتم من تطبيق الهاتف. امسح المكان هناك ثم شارك ملف المشروع (‎.3EQTO) وافتحه هنا. ربط الهاتف أو جهاز المسح مباشرة سيتوفر في إصدار لاحق.'))

export async function newBlank(name: string) {
  const p = call<Project>('project.blank', { name })
  await addProject(p)
  return p
}

export async function openSample() {
  const p = call<Project>('project.sample', { name: L('Sample floor plan') })
  await addProject(p)
  go(`/p/${p.id}`)
}

function NewProject({ close }: { close: () => void }) {
  const [name, setName] = useState('')
  const ok = name.trim().length > 0
  const withRoom = async () => {
    close()
    const p = await newBlank(name.trim())
    go(`/p/${p.id}`)
    openSheet((done) => <RoomSheet first project={p.id} close={done} />)
  }
  return (
    <Sheet title={L('Workspace.new.project')} close={close} left={<button class="textbtn" onClick={close}>{L('Cancel')}</button>}>
      <Section title={L('Workspace.project.name')} footer={L('Workspace.project.name.help')}>
        <div class="row"><input class="field wide" dir="auto" autofocus value={name} placeholder={L('Workspace.project.name')} onInput={(e) => setName(e.currentTarget.value)} /></div>
      </Section>
      <Section title={tr('How to start', 'كيف تبدأ')}>
        <button class="row" disabled={!ok} onClick={() => void scanMessage()}>
          <span class="rowicon"><Icon name="scan" /></span>
          <span class="rowlabel">{L('Workspace.start.scan')}<small>{tr('With a phone or a scanner', 'بالهاتف أو جهاز المسح')}</small></span>
        </button>
        <button class="row" disabled={!ok} onClick={() => void withRoom()}>
          <span class="rowicon"><Icon name="ruler" /></span>
          <span class="rowlabel">{tr('Draw by sizes', 'رسم بالمقاسات')}<small>{tr('Type each room’s length and width', 'اكتب طول وعرض كل غرفة')}</small></span>
        </button>
      </Section>
      <Section title={tr('Or', 'أو')}>
        <button class="row" onClick={() => { close(); void pickProjectFile() }}>
          <span class="rowicon"><Icon name="package" /></span>
          <span class="rowlabel">{tr('Open a project file (.3EQTO)', 'فتح ملف مشروع (‎.3EQTO)')}<small>{tr('Shared from the phone app', 'تمت مشاركته من تطبيق الهاتف')}</small></span>
        </button>
        <button class="row" onClick={() => { close(); void openSample() }}>
          <span class="rowicon"><Icon name="layers" /></span><span class="rowlabel">{L('Workspace.sample')}</span>
        </button>
      </Section>
    </Sheet>
  )
}

export const openSettings = () => openSheet((close) => <SettingsSheet close={close} />)

async function deleteProject(p: Project) {
  if (await confirmDelete(L('Delete this floor plan?'), L('The model, notes and photos of “%@” will be deleted. This can’t be undone.', p.name))) await removeProject(p)
}

async function copyProject(p: Project) {
  const { uuid } = await import('./model')
  const id = uuid()
  for (const f of await store.projectFiles(p.id)) await store.putFile(id, f.path, f.blob)
  await addProject({ ...structuredClone(p), id, name: p.name + tr(' (copy)', ' (نسخة)'), updatedAt: new Date().toISOString().replace(/\.\d+Z$/, 'Z') })
}

const projectMenu = (e: MouseEvent, p: Project) => openMenu(e, [
  { label: tr('Share project file (.3EQTO)', 'مشاركة ملف المشروع (‎.3EQTO)'), icon: 'package', action: () => void shareProjectFile(p) },
  { label: tr('Make a copy', 'عمل نسخة'), icon: 'duplicate', action: () => void copyProject(p) },
  { label: L('Delete'), icon: 'trash', danger: true, action: () => void deleteProject(p) },
])

/** As the language counts rooms */
function roomCount(n: number): string {
  if (!isArabic) return `${n} ${n === 1 ? 'room' : 'rooms'}`
  if (n === 1) return 'غرفة واحدة'
  if (n === 2) return 'غرفتان'
  return `${n} ${n % 100 >= 3 && n % 100 <= 10 ? 'غرف' : 'غرفة'}`
}

const summary = (p: Project) => `${roomCount(p.plan.rooms.length)} · ${area(totalArea(p.plan))} ${tr('m²', 'م²')} · ${dateText(p.updatedAt)}`

function Thumb({ id, big, icon = 'cube' }: { id: string; big?: boolean; icon?: string }) {
  const url = thumbs.value[id]
  if (url) return <img class={big ? '' : icon === 'cube' ? 'thumb' : 'thumb paper'} src={url} alt="" />
  return <div class={big ? 'ph' : 'thumb'} style={big ? { display: 'flex', alignItems: 'center', justifyContent: 'center', color: '#6c8fbd' } : undefined}><Icon name={icon} size={big ? 46 : 28} stroke={1.5} /></div>
}

/** The latest project: its model turns slowly, and follows a sideways drag; a tap opens the project */
function Latest({ p }: { p: Project }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const [live, setLive] = useState(false)
  const model = latestModel.value?.id === p.id ? latestModel.value : null
  const glb = model?.glb ?? null
  const lit = useRef<import('./litturn').LitTurntable | null>(null)
  const open = () => go(`/p/${p.id}`)
  useEffect(() => {
    if (!glb || !canvas.current) return
    const el = canvas.current
    let stop: (() => void) | null = null, gone = false
    const shown = (end: () => void) => {
      if (gone) return end()
      stop = end
      setLive(true)
    }
    if (model?.lux) {
      // Lit by its lamps: the light so far is shown, then more of it as it is worked out
      void import('./litturn').then(async (m) => {
        if (gone) return
        const t = new m.LitTurntable(el, p)
        lit.current = t
        await t.show(latestModel.peek()!)
        shown(() => t.stop())
      }).catch((e) => console.warn('lit model', e))
    } else {
      void import('./view3d').then((m) => m.turntable(el, glb)).then(shown).catch((e) => console.warn('turning model', e))
    }
    return () => {
      gone = true
      lit.current = null
      stop?.()
      setLive(false)
    }
  }, [glb])
  useEffect(() => { if (model?.lux) void lit.current?.show(model) }, [model])
  const down = useRef<{ x: number; y: number } | null>(null)
  return (
    <div class="latest">
      <div class={live ? 'view live' : 'view'} onPointerDown={(e) => { down.current = { x: e.clientX, y: e.clientY } }}
        onClick={(e) => { if (!down.current || Math.hypot(e.clientX - down.current.x, e.clientY - down.current.y) < 6) open() }}>
        <Thumb id={p.id} big />
        {glb && <canvas key={model!.at} ref={canvas} aria-label={tr('3D model', 'نموذج ثلاثي الأبعاد')} />}
      </div>
      <button class="cap" onClick={open}><div style={{ flex: 1, minWidth: 0 }}><b>{p.name}</b><div class="secondary" style={{ fontSize: '13px' }}>{summary(p)}</div></div><span class="btn primary small">{tr('Open', 'فتح')}</span></button>
    </div>
  )
}

export function Home() {
  const [search, setSearch] = useState('')
  const list = projects.value
  useEffect(() => { void refresh() }, [])
  const plans = drawings.value
  useEffect(() => {
    const t = setTimeout(() => void makeThumbs(list), 250)
    return () => clearTimeout(t)
  }, [list, plans])
  const term = search.trim().toLowerCase()
  const shown = term ? list.filter((p) => p.name.toLowerCase().includes(term)) : list
  const latest = list[0]
  return (
    <div class="page">
      <NavBar title="3Eplan"
        left={<IconButton icon="download" label={tr('Open a file', 'فتح ملف')} onClick={(e) => openMenu(e, [
          { label: tr('Open a project file (.3EQTO)', 'فتح ملف مشروع (‎.3EQTO)'), icon: 'package', action: () => void pickProjectFile() },
          { label: tr('Open a drawing (DXF, PDF, picture)', 'فتح مخطط (DXF أو PDF أو صورة)'), icon: 'fileImage', action: () => void pickDrawing() },
          { label: tr('Lighting library (IES)', 'مكتبة الإضاءة (IES)'), icon: 'library', action: () => void import('./ies').then((m) => m.openLibrary()) },
        ])} />}
        right={<IconButton icon="more" label={L('Workspace.more')} onClick={(e) => openMenu(e, [
          { label: L('Load sample floor plan'), icon: 'layers', action: () => void openSample() },
          { label: tr('Settings', 'الإعدادات'), icon: 'sliders', action: openSettings },
          { label: isArabic ? 'English' : 'العربية', icon: 'language', action: () => setLanguage(isArabic ? 'en' : 'ar') },
          { label: L('How to use'), icon: 'help', action: () => openSheet((c) => <Onboarding close={c} />) },
          { label: L('Send feedback'), icon: 'feedback', action: () => window.open('https://github.com/3EGY/3Eplan/issues', '_blank', 'noopener') },
          { label: L('Source code (open source)'), icon: 'code', action: () => window.open('https://github.com/3EGY/3Eplan', '_blank', 'noopener') },
        ])} />} />
      <div class="scroll">
        <div class="column">
          <div class="card" style={{ marginBottom: '20px' }}>
            <div class="hero">
              <img src="./icon.png" alt="" />
              <div>
                <b>3Eplan</b>
                <span class="secondary">{L('Workspace.home.subtitle')}</span>
                <div class="secondary" style={{ fontSize: '13px', marginTop: '4px' }}>{tr('Projects are saved in this browser', 'المشاريع محفوظة في هذا المتصفح')} · {isArabic ? `عدد المشاريع: ${list.length}` : `${list.length} project${list.length === 1 ? '' : 's'}`}</div>
              </div>
            </div>
          </div>
          {latest && !term && (
            <Section title={tr('Latest project', 'آخر مشروع')}>
              <Latest key={latest.id} p={latest} />
            </Section>
          )}
          {list.length > 1 && <div class="searchbar"><Icon name="search" size={18} /><input type="search" placeholder={L('Workspace.search')} value={search} onInput={(e) => setSearch(e.currentTarget.value)} /></div>}
          <Section title={L('Workspace.projects')}>
            {list.length === 0 && (
              <div>
                <Empty icon="folderPlus" title={L('Workspace.empty')} text={L('Workspace.empty.help')} />
                <div class="pad" style={{ display: 'flex', justifyContent: 'center', paddingTop: 0, paddingBottom: '22px' }}><button class="btn" onClick={() => void openSample()}><Icon name="layers" size={18} />{L('Workspace.sample')}</button></div>
              </div>
            )}
            {list.length > 0 && shown.length === 0 && <Empty icon="search" title={tr('No results', 'لا توجد نتائج')} />}
            {shown.map((p) => (
              <div class="prow" key={p.id} onContextMenu={(e) => { e.preventDefault(); projectMenu(e as unknown as MouseEvent, p) }}>
                <button onClick={() => go(`/p/${p.id}`)}>
                  <Thumb id={p.id} />
                  <div class="txt"><b>{p.name}</b><small>{summary(p)}</small></div>
                </button>
                <IconButton icon="more" label={L('Workspace.more')} onClick={(e) => projectMenu(e, p)} />
              </div>
            ))}
          </Section>
          <Section title={tr('Drawings', 'المخططات')} footer={drawings.value.length ? undefined : tr('Open a DXF, PDF or a picture of a plan to edit it and turn it into 3D.', 'افتح ملف DXF أو PDF أو صورة مخطط لتعديله وتحويله إلى ثلاثي الأبعاد.')}>
            {drawings.value.map((d) => (
              <div class="prow" key={d.id}>
                <button onClick={() => go(`/d/${d.id}`)}>
                  <Thumb id={d.id} icon="fileImage" />
                  <div class="txt"><b>{d.name}</b><small>{d.kind.toUpperCase()} · {dateText(d.updatedAt)}</small></div>
                </button>
                <IconButton icon="trash" label={L('Delete')} onClick={async () => {
                  if (await confirmDelete(tr('Delete this drawing?', 'حذف هذا المخطط؟'), d.name)) {
                    await store.deleteDrawing(d.id)
                    await refresh()
                  }
                }} />
              </div>
            ))}
            <button class="row" onClick={() => void pickDrawing()}><span class="rowicon"><Icon name="plusCircle" /></span><span class="rowlabel">{tr('Open a drawing (DXF, PDF, picture)', 'فتح مخطط (DXF أو PDF أو صورة)')}</span></button>
          </Section>
        </div>
      </div>
      <div class="scanbar">
        <div class="inner">
          <button class="btn primary" onClick={() => openSheet((close) => <NewProject close={close} />)}><Icon name="plus" />{L('Workspace.new.project')}</button>
          <button class="btn" onClick={() => void scanMessage()}><Icon name="camera" />{L('Workspace.start.scan')}</button>
        </div>
      </div>
    </div>
  )
}

