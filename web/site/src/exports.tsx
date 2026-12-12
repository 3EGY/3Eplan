// Export center: each file on its own, or everything in one package (as the app's ExportSheet)
import { useState } from 'preact/hooks'
import readmeAr from './generated/AI_README_ar.md?raw'
import readmeEn from './generated/AI_README_en.md?raw'
import blenderScript from './generated/build_whitebox.py?raw'
import { call, callBytes, callWithBytes, catalog } from './core'
import { area, isArabic, mm, tr } from './i18n'
import { shareProjectFile } from './importing'
import type { Plan } from './model'
import { planBounds, totalArea } from './model'
import type { ProjectDrawing, Stamp } from './pdf'
import { drawOverlay, drawPlan, drawTitle, fitLayout, overlayData, text } from './plan2d'
import type { Session } from './state'
import * as store from './store'
import { errorText, Icon, openSheet, saveFile, Section, Sheet, toast } from './ui'

const bytesOf = (s: string) => new TextEncoder().encode(s)
const stampOf = () => call<Stamp>('stamp')

async function pdf(): Promise<Uint8Array> {
  const { projectPDF } = await import('./pdf')
  return projectPDF(call<ProjectDrawing>('drawing'), catalog.trades)
}

/** The dimensioned plan with every trade, and the stamp band underneath */
function planImage(session: Session, width = 3000): Promise<Blob> {
  const { plan, design } = session
  const k = width / 1100, margin = 95 * k * 0.8, top = 64 * k
  const b = planBounds(plan)
  const w = Math.max(b.max.x - b.min.x, 0.5), h = Math.max(b.max.y - b.min.y, 0.5)
  const s = (width - 2 * margin) / w
  const height = Math.round(Math.min(Math.max(h * s + 2 * margin + top, width * 0.5), width * 2)), band = Math.round(width * 0.04)
  const canvas = document.createElement('canvas')
  canvas.width = width
  canvas.height = height + band
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#fff'
  ctx.fillRect(0, 0, width, height + band)
  ctx.direction = isArabic ? 'rtl' : 'ltr'
  const l = fitLayout(plan, width, height, k, margin, top)
  drawPlan(ctx, plan, l, width, height, {}, plan.stairs?.length ? call('stairs.shapes') : [])
  drawOverlay(ctx, plan, design, overlayData('image', l.s, l.k), l, { finishes: design.finishes.length > 0 })
  drawTitle(ctx, plan, session.project.name, k, 34 * k, width)
  ctx.fillStyle = '#1c5cb8'
  ctx.fillRect(0, height, width, band)
  const stamp = stampOf()
  text(ctx, stamp.line, width / 2, height + band / 2, { size: band * 0.36, weight: 500, color: '#fff' })
  return new Promise((resolve, reject) => canvas.toBlob((x) => (x ? resolve(x) : reject(new Error(tr('The picture could not be made', 'تعذّر إنشاء الصورة')))), 'image/png'))
}

const csvNames = (base: string) => ({ items: `${base} - ${tr('Elements', 'العناصر')}.csv`, routes: `${base} - ${tr('Routes', 'المسارات')}.csv` })

/** The guide for AI tools, filled in with the project */
function readme(plan: Plan, stamp: Stamp): string {
  const w = isArabic
    ? { header: '| معرّف الغرفة | الاسم | المساحة م² | ارتفاع السقف مم | الجدران |', none: '(بدون نص)', photos: ' الصور: ', note: 'ملاحظة', measure: 'القياس', noNotes: '- (لا توجد ملاحظات)', scanned: 'بالمسح', measured: 'فعلي', noMeasured: '- (لا توجد قياسات فعلية)' }
    : { header: '| Room id | Name | Area m² | Height mm | Walls |', none: '(no text)', photos: ' Photos: ', note: 'Note', measure: 'Measurement', noNotes: '- (no annotations)', scanned: 'scanned', measured: 'measured', noMeasured: '- (no tape-measured values)' }
  const rooms = [w.header, '|---|---|---|---|---|', ...plan.rooms.map((r) => `| ${r.id} | ${r.name} | ${area(r.area)} | ${mm(r.height)} | ${plan.walls.filter((x) => x.roomIds.includes(r.id)).map((x) => x.id).join(', ')} |`)].join('\n') + '\n'
  const notes = [...plan.annotations].sort((a, b) => a.number - b.number).map((a) => a.kind === 'note'
    ? `- ${w.note} ${a.number} @ (${mm(a.position.x)}, ${mm(a.position.y)}, ${mm(a.position.z)}) mm: ${a.text || w.none}${a.photos.length ? w.photos + a.photos.join(', ') : ''}`
    : `- ${w.measure} ${a.number}: ${mm(a.distance ?? 0)} mm ${a.text}`).join('\n') || w.noNotes
  const measured = plan.walls.filter((x) => x.measuredLength).map((x) => `- ${x.id}: ${w.scanned} ${mm(x.length)} mm, ${w.measured} ${mm(x.measuredLength!)} mm`).join('\n') || w.noMeasured
  const lines = (isArabic ? readmeAr : readmeEn).split('\n')
  lines.splice(Math.min(1, lines.length), 0, '', `> ${stamp.exportLine} · ${stamp.createdLine}`)
  const values: Record<string, string> = {
    FILE_BASE: stamp.fileBase, PROJECT_NAME: plan.meta.projectName, DATE: plan.meta.createdAt.slice(0, 16).replace('T', ' '), TOTAL_AREA: area(totalArea(plan)),
    ROOM_COUNT: String(plan.rooms.length), ROOM_TABLE: rooms, ANNOTATIONS: notes + '\n', MEASURED: measured,
  }
  return lines.join('\n').replace(/\{\{([A-Z_]+)\}\}/g, (all, key) => values[key] ?? all)
}

/** Everything in one ZIP: documents, 3D and the material for AI tools */
async function fullPackage(session: Session): Promise<Uint8Array> {
  const { plan, design, project } = session
  const stamp = stampOf(), base = stamp.fileBase
  const files: [string, Uint8Array][] = []
  const addBlob = async (name: string, b: Blob) => { files.push([name, new Uint8Array(await b.arrayBuffer())]) }
  files.push([`${base}.pdf`, await pdf()], [`${base}.dxf`, callBytes('export.dxf')], [`${base}.xlsx`, callBytes('export.xlsx')])
  await addBlob(`${base}.png`, await planImage(session))
  if (design.items.length || design.routes.length || design.finishes.length) {
    files.push(['trades.json', callBytes('export.trades')])
    const csv = call<{ items?: string; routes?: string }>('export.csv'), names = csvNames(base)
    if (csv.items) files.push([names.items, bytesOf(csv.items)])
    if (csv.routes) files.push([names.routes, bytesOf(csv.routes)])
  }
  const box = call<{ obj: string; mtl: string }>('export.whitebox')
  files.push(['whitebox.obj', bytesOf(box.obj)], ['whitebox.mtl', bytesOf(box.mtl)], ['whitebox.glb', callBytes('export.whitebox:glb')], ['whitebox.usda', callBytes('export.whitebox:usda')], ['scene.json', callBytes('export.scene')])
  const model = call<{ obj: string; mtl: string }>('export.obj')
  files.push([`${base}_3D.glb`, callBytes('export.glb')], [`${base}_3D.obj`, bytesOf(model.obj)], [`${base}_3D.mtl`, bytesOf(model.mtl)])
  const stored = new Map((await store.projectFiles(project.id)).map((f) => [f.path, f.blob]))
  for (const path of new Set([...plan.annotations.flatMap((a) => a.photos), ...plan.sitePhotos.map((p) => p.path), 'roomplan_original.usdz'])) {
    const blob = stored.get(path)
    if (blob) await addBlob(path, blob)
  }
  const { renderShots } = await import('./view3d')
  for (const shot of await renderShots(plan)) {
    const photo = shot.photo && stored.get(shot.photo)
    if (photo) await addBlob(`ai_images/${shot.id}_photo.jpg`, photo)
    await addBlob(`ai_images/${shot.id}_whitebox.png`, shot.whitebox)
    await addBlob(`ai_images/${shot.id}_depth.png`, shot.depth)
  }
  files.push(['build_whitebox.py', bytesOf(`# ${stamp.exportLine}\n# ${stamp.createdLine}\n${blenderScript}`)], ['AI_README.md', bytesOf(readme(plan, stamp))])
  call('files.clear')
  for (const [name, data] of files) callWithBytes(`files.add:${base}/${name}`, data)
  return callBytes('files.zip')
}

type Kind = 'pdf' | 'dxf' | 'png' | 'viewer' | 'glb' | 'obj' | 'usdz' | 'xlsx' | 'csv' | 'project' | 'package'

async function make(kind: Kind, session: Session, progress: (fraction: number) => void) {
  const base = stampOf().fileBase
  switch (kind) {
    case 'pdf': return saveFile(await pdf(), `${base}.pdf`, 'application/pdf')
    case 'dxf': return saveFile(callBytes('export.dxf'), `${base}.dxf`, 'application/dxf')
    case 'png': return saveFile(await planImage(session), `${base}.png`)
    case 'viewer': {
      const { viewerFile } = await import('./viewerExport')
      return saveFile(await viewerFile(session, progress), `${base}_Viewer.html`, 'text/html')
    }
    case 'glb': return saveFile(callBytes('export.glb'), `${base}_3D.glb`, 'model/gltf-binary')
    case 'usdz': {
      const { usdz } = await import('./view3d')
      return saveFile(await usdz(), `${base}_3D.usdz`, 'model/vnd.usdz+zip')
    }
    case 'obj': {
      const m = call<{ obj: string; mtl: string }>('export.obj')
      call('files.clear')
      callWithBytes(`files.add:${base}_3D.obj`, bytesOf(m.obj))
      callWithBytes(`files.add:${base}_3D.mtl`, bytesOf(m.mtl))
      return saveFile(callBytes('files.zip'), `${base}_3D_OBJ.zip`, 'application/zip')
    }
    case 'xlsx': return saveFile(callBytes('export.xlsx'), `${base}.xlsx`, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
    case 'csv': {
      const csv = call<{ items?: string; routes?: string }>('export.csv'), names = csvNames(base)
      if (csv.items) saveFile(csv.items, names.items, 'text/csv')
      if (csv.routes) setTimeout(() => saveFile(csv.routes!, names.routes, 'text/csv'), csv.items ? 400 : 0)
      return
    }
    case 'project': return shareProjectFile(session.project)
    case 'package': return saveFile(await fullPackage(session), `${base}.zip`, 'application/zip')
  }
}

export const openExport = (session: Session) => openSheet((close) => <ExportSheet session={session} close={close} />)

function ExportSheet({ session, close }: { session: Session; close: () => void }) {
  const [working, setWorking] = useState<Kind | null>(null)
  const [progress, setProgress] = useState(0)
  const [error, setError] = useState('')
  const stamp = stampOf(), base = stamp.fileBase, layers = catalog.planLayers.length
  const run = async (kind: Kind) => {
    setWorking(kind)
    setProgress(0)
    setError('')
    await new Promise((r) => setTimeout(r, 40))
    try {
      await make(kind, session, setProgress)
      toast(tr('Saved to your downloads', 'تم الحفظ في التنزيلات'))
    } catch (e) {
      console.warn(e)
      setError(tr('Export failed: ', 'تعذّر التصدير: ') + errorText(e))
    }
    setWorking(null)
  }
  const row = (kind: Kind, icon: string, color: string, title: string, detail: string, file: string) => (
    <button class="row exportrow" disabled={!!working} onClick={() => void run(kind)}>
      <span class="ic" style={{ background: `color-mix(in srgb, ${color} 14%, transparent)`, color }}><Icon name={icon} /></span>
      <span class="rowlabel"><b>{title}</b><small>{detail}</small><small class="filename" dir="ltr">{file}</small></span>
      {working === kind ? (kind === 'viewer' && progress > 0 ? <span class="secondary" dir="ltr">{Math.round(progress * 100)}%</span> : <span class="spinner" />) : <span class="tick"><Icon name="download" /></span>}
    </button>
  )
  const lists = session.design.items.length > 0 || session.design.routes.length > 0
  return (
    <Sheet title={tr('Export center', 'مركز التصدير')} close={close} wide left={<span />} right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      <Section>
        <div class="pad">
          <b>{session.project.name}</b>
          <div class="secondary" style={{ fontSize: '13px' }}>{tr('File name: ', 'اسم الملف: ') + base}</div>
          <div class="secondary" style={{ fontSize: '13px', marginTop: '6px' }}>{tr('Printed inside every file:', 'يُطبع داخل كل ملف:')} 3Eplan · {session.project.name} · {stamp.createdLine}</div>
        </div>
      </Section>
      {error && <div class="warnbox"><Icon name="warning" />{error}</div>}
      <Section title={tr('Interactive viewer', 'ملف العرض التفاعلي')} footer={tr('Works the light out first: it takes a little while.', 'يحسب الإضاءة أولًا، فيأخذ بعض الوقت.')}>
        {row('viewer', 'light', '#ff9f0a', tr('Project viewer (HTML)', 'ملف عرض المشروع (HTML)'), tr('One file that opens in any browser, with no app: the plan by its layers and the lit 3D model. Turn the lamps on and off from their switches, pick the time of day, walk into the rooms. For viewing only.', 'ملف واحد يفتح في أي متصفح بدون تطبيق: المخطط بطبقاته والمجسم ثلاثي الأبعاد مضاءً. شغّل اللمبات وأطفئها من مفاتيحها، واختر وقت اليوم، وادخل الغرف. للعرض فقط.'), `${base}_Viewer.html`)}
      </Section>
      <Section title={tr('Drawings', 'الرسومات')}>
        {row('pdf', 'fileText', '#d70015', tr('Layered PDF', 'PDF بالطبقات'), tr(`${layers} layers: architecture and every trade, existing and proposed. A page per trade and a layers index. Show or hide layers in any PDF reader.`, `${layers} طبقة: المعماري وكل التخصصات (قائم ومقترح)، وصفحة لكل تخصص وفهرس للطبقات. يمكن إظهار الطبقات وإخفاؤها في أي قارئ PDF.`), `${base}.pdf`)}
        {row('dxf', 'layers', '#e07800', tr('AutoCAD DXF', 'ملف DXF لأوتوكاد'), tr(`AutoCAD 2007, UTF-8, millimetres. The same ${layers} layers, with a title block.`, `أوتوكاد 2007، UTF-8، بالمليمتر. الطبقات نفسها (${layers} طبقة) مع لوحة بيانات.`), `${base}.dxf`)}
        {row('png', 'image', '#1d8a3d', tr('Plan image', 'صورة المخطط'), tr('Dimensioned plan with the elements of every trade', 'المخطط بالأبعاد مع عناصر كل التخصصات'), `${base}.png`)}
      </Section>
      <Section title={tr('3D model with every trade', 'المجسم ثلاثي الأبعاد بكل التخصصات')} footer={tr('Walls, floors, ceilings, doors and windows, and every element and route of every trade, each with its details.', 'الحوائط والأرضيات والأسقف والأبواب والشبابيك، وكل عناصر ومسارات التخصصات، ومع كل عنصر بياناته.')}>
        {row('glb', 'cube', '#0f9d8a', 'GLB', tr('For web viewers, Blender and most 3D programs', 'لعارضات الويب و Blender ومعظم برامج ثلاثي الأبعاد'), `${base}_3D.glb`)}
        {row('obj', 'cube', '#0f9d8a', 'OBJ', tr('With its materials file, in a ZIP', 'مع ملف الخامات داخل ZIP'), `${base}_3D_OBJ.zip`)}
        {row('usdz', 'cube', '#0f9d8a', 'USDZ', tr('Opens on iPhone and iPad', 'يفتح على الآيفون والآيباد'), `${base}_3D.usdz`)}
      </Section>
      <Section title={tr('Quantities', 'الحصر')}>
        {row('xlsx', 'table', '#1ba3a3', tr('Quantity takeoff (Excel)', 'حصر الكميات (Excel)'), tr('Summary, a sheet per trade, rooms and surfaces, elements', 'ملخص، ورقة لكل تخصص، الغرف والأسطح، العناصر'), `${base}.xlsx`)}
        {lists && row('csv', 'list', '#5856d6', tr('Element and route lists (CSV)', 'قوائم العناصر والمسارات (CSV)'), tr('For spreadsheets and other programs', 'للجداول والبرامج الأخرى'), csvNames(base).items)}
      </Section>
      <Section title={tr('Project', 'المشروع')}>
        {row('project', 'package', '#8944ab', tr('Project file (.3EQTO)', 'ملف المشروع (‎.3EQTO)'), tr('The whole project with all its details. Open it in the phone app, or here on another computer.', 'المشروع كاملًا بكل تفاصيله. افتحه في تطبيق الهاتف، أو هنا على جهاز آخر.'), `${base}.3EQTO`)}
        {row('package', 'download', '#0a6ed1', tr('Full package (ZIP)', 'الحزمة الكاملة (ZIP)'), tr('Everything above, plus the empty-room whitebox (OBJ / USDA / GLB), photos, scene.json and a guide for AI tools', 'كل ما سبق، مع الغرفة الفارغة (OBJ / USDA / GLB) والصور و scene.json ودليل لأدوات الذكاء الاصطناعي'), `${base}.zip`)}
      </Section>
    </Sheet>
  )
}
