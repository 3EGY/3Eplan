// Drawings opened from DXF, PDF or pictures: look, measure, set the scale, layers, edit, 3D and export
import { lazy, Suspense } from 'preact/compat'
import { useEffect, useMemo, useRef, useState } from 'preact/hooks'
import type { Answer, Drawing, Opened, View } from './cad'
import { buildPaths, DrawingDoc, leaveCore, drawDrawing, fitView, pathLength, polygonArea, shapesOf, snap, stampFor, summary, toScreen } from './cad'
import type { LineOptions, PDFDocument, Picture } from './cadread'
import { DrawingCanvas, ViewPort } from './cadview'
import { call, callBytes, callWithBytes } from './core'
import { parseNumber, tr } from './i18n'
import type { Vec2 } from './model'
import { len, now, sub } from './model'
import { go, refresh } from './state'
import * as store from './store'
import { ask, askText, attempt, busy, cls, confirmDelete, Empty, errorText, Icon, IconButton, message, NavBar, openMenu, openSheet, Row, saveFile, Section, Sheet, StepRow, TextRow, toast, Toggle } from './ui'

const DrawingEditor = lazy(() => import('./cadedit').then((m) => ({ default: m.DrawingEditor })))
const Drawing3D = lazy(() => import('./cad3d').then((m) => ({ default: m.Drawing3D })))

// MARK: - Opening a file

type FileKind = 'dxf' | 'pdf' | 'image'
const extension = (name: string) => name.split('.').pop()?.toLowerCase() ?? ''
const plainName = (name: string) => name.replace(/\.[^.]+$/, '')

export async function importDrawing(file: File) {
  const bytes = new Uint8Array(await file.arrayBuffer())
  const ext = extension(file.name)
  const kind: FileKind | null = ext === 'dxf' ? 'dxf'
    : bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46 ? 'pdf'
      : file.type.startsWith('image/') || ['png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif', 'heic'].includes(ext) ? 'image' : null
  if (!kind) {
    await message(tr('Can’t open this drawing', 'تعذّر فتح هذا المخطط'), tr('Open a DXF, a PDF or a picture of a plan.', 'افتح ملف DXF أو PDF أو صورة مخطط.'))
    return
  }
  openSheet((close) => <ImportSheet file={file} bytes={bytes} kind={kind} close={close} />)
}

const pause = () => new Promise((r) => setTimeout(r, 40))

function ImportSheet({ file, bytes, kind, close }: { file: File; bytes: Uint8Array; kind: FileKind; close: () => void }) {
  const [name, setName] = useState(plainName(file.name))
  const [opened, setOpened] = useState<Opened | null>(null)
  const [working, setWorking] = useState(tr('Reading the file…', 'جاري قراءة الملف…'))
  const [failure, setFailure] = useState('')
  const [pages, setPages] = useState(1)
  const [page, setPage] = useState(1)
  const [scan, setScan] = useState(false)
  const [hasLines, setHasLines] = useState(false)
  const [options, setOptions] = useState<LineOptions>({ threshold: null, minLength: 14, straighten: true })
  const pdf = useRef<PDFDocument | null>(null)
  const vector = useRef<Opened | null>(null)
  const picture = useRef<Picture | null>(null)
  const port = useMemo(() => new ViewPort(), [])
  const turn = useRef(0)
  const findsLines = kind === 'image' || (kind === 'pdf' && scan)

  /** Runs one step of the reading; only the newest one is shown */
  const step = async (text: string, work: (mine: () => boolean) => Promise<void>) => {
    const id = ++turn.current
    setWorking(text)
    setFailure('')
    await pause()
    try {
      await work(() => id === turn.current)
    } catch (e) {
      console.warn(e)
      if (id === turn.current) setFailure(errorText(e))
    }
    if (id === turn.current) setWorking('')
  }

  const trace = async (mine: () => boolean, o: LineOptions, asScan: boolean) => {
    const { findLines } = await import('./cadread')
    if (!mine() || !picture.current) return
    const first = !opened
    const out = findLines(picture.current, o, name, asScan)
    if (asScan) out.drawing.detail = tr(`Page ${page}, lines from the picture`, `صفحة ${page}، خطوط من الصورة`)
    setOpened(out)
    if (first) port.fit()
  }

  const loadPage = (number: number) => step(tr('Reading the file…', 'جاري قراءة الملف…'), async (mine) => {
    const { readPage, renderPage } = await import('./cadread')
    const read = await readPage(pdf.current!, number, name)
    if (!mine()) return
    const out = call<Answer>('drawing.open', { drawing: read.drawing }).drawing
    const lines = out.drawing.entities.length
    const scanned = lines < 30 && (read.images > 0 || lines === 0)
    vector.current = out
    setHasLines(lines > 0)
    setScan(scanned)
    port.fit()
    if (!scanned) return setOpened(out)
    picture.current = await renderPage(pdf.current!, number)
    if (mine()) await trace(mine, options, true)
  })

  const switchMode = (on: boolean) => {
    setScan(on)
    port.fit()
    if (!on) {
      turn.current++
      setWorking('')
      setOpened(vector.current)
      return
    }
    void step(tr('Finding the lines…', 'جاري استخراج الخطوط…'), async (mine) => {
      const { renderPage } = await import('./cadread')
      picture.current = await renderPage(pdf.current!, page)
      if (mine()) await trace(mine, options, true)
    })
  }

  const change = (next: Partial<LineOptions>) => {
    const o = { ...options, ...next }
    setOptions(o)
    void step(tr('Finding the lines…', 'جاري استخراج الخطوط…'), (mine) => trace(mine, o, kind === 'pdf'))
  }

  useEffect(() => {
    void step(tr('Reading the file…', 'جاري قراءة الملف…'), async (mine) => {
      if (kind === 'dxf') {
        setOpened(callWithBytes<Answer>(`drawing.readDXF:${name}`, bytes).drawing)
        return
      }
      const reader = await import('./cadread')
      if (kind === 'image') {
        picture.current = await reader.readPicture(file)
        if (mine()) await trace(mine, options, false)
        return
      }
      try {
        pdf.current = await reader.openPDF(bytes.slice())
      } catch {
        throw new Error(tr('This PDF can’t be read.', 'تعذّرت قراءة ملف PDF هذا.'))
      }
      setPages(pdf.current.numPages)
    }).then(() => { if (pdf.current) void loadPage(1) })
    return () => { turn.current++; leaveCore(); void pdf.current?.loadingTask.destroy() }
  }, [])

  const save = async () => {
    if (!opened) return
    const out = await busy(tr('Saving the drawing…', 'جاري حفظ المخطط…'), async () => {
      const at = now()
      const d: Drawing = { ...opened.drawing, name: name.trim(), createdAt: at, updatedAt: at, originalFile: `original.${extension(file.name) || 'jpg'}` }
      let underlay: Blob | undefined
      if (findsLines && picture.current) {
        underlay = await new Promise<Blob | undefined>((r) => picture.current!.canvas.toBlob((b) => r(b ?? undefined), 'image/jpeg', 0.8))
        d.underlayFile = 'underlay.jpg'
      } else {
        delete d.underlayFile
        delete d.underlayRect
      }
      await store.putDrawing({ id: d.id, name: d.name, createdAt: at, updatedAt: at, kind: d.source === 'image' ? 'photo' : d.source === 'scan' ? 'pdf' : d.source, drawing: d, underlay, original: new Blob([bytes as BlobPart], { type: file.type }) })
      await refresh()
      return d.id
    })
    if (!out) return
    close()
    go(`/d/${out}`)
  }

  const paths = useMemo(() => opened && buildPaths(opened), [opened])
  return (
    <Sheet title={tr('Open drawing', 'فتح مخطط')} close={close} wide tall left={<button class="textbtn" onClick={close}>{tr('Cancel', 'إلغاء')}</button>}
      right={<button class="textbtn bold" disabled={!opened || !!working || !name.trim()} onClick={() => void save()}>{tr('Save', 'حفظ')}</button>}>
      <div class="importpage">
        <div class="stage">
          {failure ? <Empty icon="warning" title={tr('Can’t open this drawing', 'تعذّر فتح هذا المخطط')} text={failure} />
            : opened && paths && <DrawingCanvas open={opened} paths={paths} port={port} underlay={findsLines ? picture.current?.canvas : null} />}
          {working && <div class={opened ? 'floating tl' : 'boot'}><span class={cls(opened ? 'btn small' : 'secondary')}><span class="spinner" />{working}</span></div>}
        </div>
        {!failure && (
          <div class="importside">
            <Section footer={opened ? summary(opened) : undefined}><TextRow label={tr('Drawing name', 'اسم المخطط')} value={name} onChange={setName} /></Section>
            {kind === 'pdf' && (pages > 1 || hasLines) && (
              <Section footer={scan
                ? tr('For scanned plans: the page is read as a picture and its lines are traced.', 'للمخططات الممسوحة ضوئيًا: تُقرأ الصفحة كصورة وتُستخرج خطوطها.')
                : tr('Lines drawn in the PDF are used as they are (plans saved from AutoCAD).', 'تُستخدم الخطوط المرسومة في ملف PDF كما هي (المخططات المحفوظة من أوتوكاد).')}>
                {pages > 1 && <StepRow label={tr('Page', 'الصفحة')} value={page} min={1} max={pages} text={tr(`${page} of ${pages}`, `${page} من ${pages}`)} onChange={(p) => { setPage(p); void loadPage(p) }} />}
                {hasLines && <Toggle label={tr('Find lines in the page picture', 'استخرج الخطوط من صورة الصفحة')} value={scan} onChange={switchMode} />}
              </Section>
            )}
            {findsLines && (
              <Section title={tr('Lines from the picture', 'الخطوط من الصورة')} footer={tr('A sharp, straight photo of the plan on a flat surface works best. After saving, set the scale with a known distance.', 'أفضل نتيجة مع صورة واضحة ومستقيمة للمخطط على سطح مستوٍ. بعد الحفظ حدّد المقياس بمسافة معروفة.')}>
                <Toggle label={tr('Automatic darkness', 'درجة الحبر تلقائيًا')} value={options.threshold === null} onChange={(on) => change({ threshold: on ? null : 128 })} />
                {options.threshold !== null && (
                  <label class="row"><span class="rowlabel">{tr(`Ink darker than ${options.threshold}`, `الحبر أغمق من ${options.threshold}`)}
                    <input type="range" min={10} max={245} step={5} value={options.threshold} onChange={(e) => change({ threshold: Number(e.currentTarget.value) })} /></span></label>
                )}
                <label class="row"><span class="rowlabel">{tr(`Leave out lines shorter than ${options.minLength} px`, `تجاهل الخطوط الأقصر من ${options.minLength} بكسل`)}
                  <input type="range" min={4} max={80} step={2} value={options.minLength} onChange={(e) => change({ minLength: Number(e.currentTarget.value) })} /></span></label>
                <Toggle label={tr('Straighten to horizontal and vertical', 'اجعل الخطوط أفقية ورأسية تمامًا')} value={options.straighten} onChange={(v) => change({ straighten: v })} />
              </Section>
            )}
          </div>
        )}
      </div>
    </Sheet>
  )
}

// MARK: - The drawing's page

export function DrawingScreen({ id }: { id: string }) {
  const [doc, setDoc] = useState<DrawingDoc | null>(null)
  const [failure, setFailure] = useState('')
  useEffect(() => {
    let alive = true, made: DrawingDoc | null = null
    void (async () => {
      const stored = await store.getDrawing(id)
      if (!stored) return alive && setFailure(tr('This drawing is not in this browser', 'هذا المخطط غير موجود في هذا المتصفح'))
      try {
        const underlay = stored.underlay ? await createImageBitmap(stored.underlay).catch(() => null) : null
        if (!alive) return
        made = new DrawingDoc(stored, underlay)
        setDoc(made)
      } catch (e) {
        if (alive) setFailure(errorText(e))
      }
    })()
    const hide = () => { if (document.hidden) void made?.saveNow() }
    document.addEventListener('visibilitychange', hide)
    return () => {
      alive = false
      document.removeEventListener('visibilitychange', hide)
      void made?.saveNow().then(refresh)
    }
  }, [id])
  if (failure) return <div class="page"><NavBar title="3Eplan" back={() => go('/')} /><Empty icon="warning" title={failure} /></div>
  if (!doc) return <div class="page"><div class="boot"><span class="spinner" /></div></div>
  return <DrawingPage doc={doc} />
}

type Tool = 'look' | 'measure' | 'scale'
const wait = <div class="page"><div class="boot"><span class="spinner" /></div></div>

function DrawingPage({ doc }: { doc: DrawingDoc }) {
  const rev = doc.rev.value
  const [place, setPlace] = useState<'page' | 'edit' | '3d'>('page')
  const [tool, setToolValue] = useState<Tool>('look')
  const [marks, setMarks] = useState<Vec2[]>([])
  const [closed, setClosed] = useState(false)
  const [picture, setPicture] = useState(true)
  const port = useMemo(() => new ViewPort(), [])
  const d = doc.d

  const setTool = (t: Tool) => {
    setToolValue(t)
    setMarks([])
    setClosed(false)
  }

  const tapped = (p: Vec2, upp: number) => {
    if (tool === 'look') return
    const at = snap(p, doc.snaps(false), 18 * upp) ?? p
    if (tool === 'measure') return setMarks([...marks, at])
    const next = marks.length >= 2 ? [at] : [...marks, at]
    setMarks(next)
    if (next.length === 2) void calibrate(next[0], next[1])
  }

  const calibrate = async (a: Vec2, b: Vec2) => {
    const text = await askText(tr('Real distance', 'المسافة الحقيقية'), '', tr('In metres, e.g. 3.25', 'بالمتر، مثلًا 3.25'), tr('Set the scale', 'اضبط المقياس'))
    const metres = text === null ? null : parseNumber(text)
    if (metres === null || metres <= 0 || len(sub(a, b)) <= 0) {
      setMarks([])
      if (text !== null) toast(tr('Enter the distance in metres, e.g. 3.25', 'اكتب المسافة بالمتر، مثلًا 3.25'), true)
      return
    }
    doc.edit('calibrate', { x: a.x, y: a.y, x2: b.x, y2: b.y, value: metres })
    setTool('measure')
    toast(tr('The scale is set', 'تم ضبط المقياس'))
  }

  const over = useMemo(() => marks.length === 0 ? undefined : (ctx: CanvasRenderingContext2D, _: number, w: number, h: number, v: View) => {
    const pts = marks.map((m) => toScreen(v, w, h, m)), color = tool === 'scale' ? '#8944ab' : '#e07800'
    ctx.strokeStyle = ctx.fillStyle = color
    ctx.lineWidth = 2.5
    ctx.lineJoin = 'round'
    ctx.beginPath()
    pts.forEach((p, i) => (i ? ctx.lineTo(p.x, p.y) : ctx.moveTo(p.x, p.y)))
    if (closed && pts.length >= 3) {
      ctx.closePath()
      ctx.globalAlpha = 0.14
      ctx.fill()
      ctx.globalAlpha = 1
    }
    ctx.stroke()
    for (const p of pts) {
      ctx.beginPath()
      ctx.arc(p.x, p.y, 5, 0, 7)
      ctx.fillStyle = '#fff'
      ctx.fill()
      ctx.stroke()
    }
  }, [marks, closed, tool])

  if (place === 'edit') return <Suspense fallback={wait}><DrawingEditor doc={doc} port={port} close={() => setPlace('page')} /></Suspense>
  if (place === '3d') return <Suspense fallback={wait}><Drawing3D doc={doc} close={() => setPlace('page')} /></Suspense>

  const toolButton = (title: string, icon: string, on: boolean, act: () => void) => (
    <button class={cls('toolbtn', on && 'on')} onClick={act}><Icon name={icon} size={21} /><span>{title}</span></button>
  )
  const m = d.metresPerUnit
  const lengthText = (u: number) => (m === undefined ? `${u.toFixed(1)} ${tr('units', 'وحدة')}` : u * m < 1 ? `${(u * m * 100).toFixed(1)} ${tr('cm', 'سم')}` : `${(u * m).toFixed(2)} ${tr('m', 'م')}`)
  const areaText = (u: number) => (m === undefined ? `${u.toFixed(0)} ${tr('sq. units', 'وحدة²')}` : `${(u * m * m).toFixed(2)} ${tr('m²', 'م²')}`)

  return (
    <div class="page">
      <NavBar title={d.name} back={() => go('/')} right={<IconButton icon="share" label={tr('Export', 'تصدير')} onClick={(e) => openMenu(e, [
        { label: tr('AutoCAD DXF', 'ملف DXF لأوتوكاد'), icon: 'layers', action: () => void exportDXF(doc) },
        { label: tr('PDF', 'ملف PDF'), icon: 'fileText', action: () => void exportPDF(doc) },
        { label: tr('Image (PNG)', 'صورة (PNG)'), icon: 'image', action: () => void exportPNG(doc) },
        !!doc.stored.original && { label: tr('The original file', 'الملف الأصلي'), icon: 'download', action: () => saveFile(doc.stored.original!, `${stampFor(d).fileBase}${d.originalFile?.replace(/^original/, '') ?? ''}`) },
        { label: tr('Rename', 'إعادة التسمية'), icon: 'pencil', action: () => void rename(doc) },
      ])} />} />
      <div class="work">
        <div class="stage">
          <DrawingCanvas open={doc.open} paths={doc.paths} port={port} rev={rev} underlay={picture ? doc.underlay : null} over={over} onTap={tapped} cursor={tool === 'look' ? 'grab' : 'crosshair'} />
          <div class="floating tr">
            <IconButton icon="fit" label={tr('Fit to screen', 'ملء الشاشة')} onClick={() => port.fit()} />
            <IconButton icon="zoomIn" label={tr('Zoom in', 'تكبير')} onClick={() => port.zoom(1.4)} />
            <IconButton icon="zoomOut" label={tr('Zoom out', 'تصغير')} onClick={() => port.zoom(1 / 1.4)} />
          </div>
        </div>
        {tool === 'measure' ? (
          <div class="dock">
            <div class="hrow">
              {marks.length === 0 ? <span class="grow secondary">{tr('Tap points on the drawing; they snap to line ends.', 'اضغط نقاطًا على الرسم؛ تلتصق بأطراف الخطوط.')}</span> : (
                <span class="grow hrow values">
                  <span><small>{tr('Length', 'الطول')}</small><b>{lengthText(pathLength(closed && marks.length >= 3 ? [...marks, marks[0]] : marks))}</b></span>
                  {closed && marks.length >= 3 && <span><small>{tr('Area', 'المساحة')}</small><b>{areaText(polygonArea(marks))}</b></span>}
                </span>
              )}
              <button class={cls('btn small', closed && 'on')} onClick={() => setClosed(!closed)}>{tr('Closed area', 'مساحة مغلقة')}</button>
              <button class="btn small" disabled={!marks.length} onClick={() => setMarks(marks.slice(0, -1))}><Icon name="undo" size={17} />{tr('Undo', 'تراجع')}</button>
              <button class="btn small" disabled={!marks.length} onClick={() => setMarks([])}><Icon name="close" size={17} />{tr('Clear', 'مسح')}</button>
            </div>
          </div>
        ) : (
          <div class={cls('hintbar', tool === 'look' && m === undefined && 'warn')}>
            {tool === 'scale' ? (marks.length < 2
              ? tr('Tap the two ends of a distance you know (a wall, a door, a dimension line).', 'اضغط على طرفي مسافة تعرف طولها (حائط أو باب أو خط أبعاد).')
              : tr('Enter the real distance.', 'اكتب المسافة الحقيقية.'))
              : m === undefined ? tr('The scale is not set yet. Tap “Scale” to set it, then measure lengths and areas.', 'لم يُحدَّد المقياس بعد. اضغط «المقياس» لتحديده، ثم قِس الأطوال والمساحات.')
                : d.source === 'image' || d.source === 'scan' ? tr('Tap “Edit” to erase, draw, move and clean up the traced lines before exporting to AutoCAD.', 'اضغط «تحرير» لمسح الخطوط المستخرجة ورسمها ونقلها وتنظيفها قبل التصدير إلى أوتوكاد.')
                  : summary(doc.open)}
          </div>
        )}
        <div class="toolbar bottom tools">
          {toolButton(tr('Move', 'تحريك'), 'hand', tool === 'look', () => setTool('look'))}
          {toolButton(tr('Measure', 'قياس'), 'ruler', tool === 'measure', () => setTool('measure'))}
          {toolButton(tr('Scale', 'المقياس'), 'length', tool === 'scale', () => openScale(doc, () => setTool('scale')))}
          {toolButton(tr('Edit', 'تحرير'), 'draw', false, () => { setTool('look'); setPlace('edit') })}
          {toolButton('3D', 'cube', false, () => { setTool('look'); setPlace('3d') })}
          {toolButton(tr('Layers', 'الطبقات'), 'layers', false, () => openLayers(doc, { picture, onPicture: setPicture }))}
        </div>
      </div>
    </div>
  )
}

async function rename(doc: DrawingDoc) {
  const name = await askText(tr('Rename drawing', 'إعادة تسمية المخطط'), doc.d.name, tr('Name', 'الاسم'))
  if (name) doc.set({ ...doc.d, name })
}

// MARK: - Layers and scale

export const setLayerVisible = (doc: DrawingDoc, id: string | null, visible: boolean, record = false) =>
  doc.set({ ...doc.d, layers: doc.d.layers.map((l) => (id === null || l.id === id ? { ...l, visible } : l)) }, record)

export function openLayers(doc: DrawingDoc, o: { picture?: boolean; onPicture?: (v: boolean) => void; record?: boolean } = {}) {
  openSheet((close) => <LayersSheet doc={doc} close={close} {...o} />)
}

/** Asks which layer takes a layer's elements, and moves them */
export function moveLayer(doc: DrawingDoc, id: string, e: MouseEvent, done?: (to: string) => void) {
  const count = doc.d.entities.filter((x) => x.layer === id).length
  const others = doc.d.layers.filter((l) => l.id !== id)
  if (!others.length) return toast(tr('There is no other layer', 'لا توجد طبقة أخرى'), true)
  openMenu(e, others.map((l) => ({
    label: l.id,
    action: async () => {
      const i = await ask(tr(`Move “${id}” into “${l.id}”?`, `نقل «${id}» إلى «${l.id}»؟`), tr(`Elements: ${count}`, `عدد العناصر: ${count}`), [
        { label: tr('Move and remove the empty layer', 'نقل وحذف الطبقة الفارغة') }, { label: tr('Move and keep it empty', 'نقل مع إبقائها فارغة') }, { label: tr('Cancel', 'إلغاء'), cancel: true }])
      if (i !== 0 && i !== 1) return
      if (attempt(() => doc.edit('mergeLayer', { layer: id, to: l.id, remove: i === 0 }))) {
        toast(tr(`“${id}” moved into “${l.id}”`, `تم نقل «${id}» إلى «${l.id}»`))
        done?.(l.id)
      }
    },
  })))
}

export const showOnlyLayer = (doc: DrawingDoc, id: string) => doc.set({ ...doc.d, layers: doc.d.layers.map((l) => ({ ...l, visible: l.id === id })) }, true)
/** Everything but this layer */
export const hideOnlyLayer = (doc: DrawingDoc, id: string) => doc.set({ ...doc.d, layers: doc.d.layers.map((l) => ({ ...l, visible: l.id !== id })) }, true)

export async function renameLayer(doc: DrawingDoc, id: string): Promise<string | null> {
  const name = await askText(tr('Rename layer', 'إعادة تسمية الطبقة'), id, tr('Layer name', 'اسم الطبقة'))
  if (!name || name === id) return null
  return attempt(() => { doc.edit('renameLayer', { layer: id, to: name }); return name })
}

export async function deleteLayer(doc: DrawingDoc, id: string): Promise<boolean> {
  const count = doc.d.entities.filter((x) => x.layer === id).length
  if (doc.d.layers.length < 2) {
    toast(tr('A drawing keeps at least one layer', 'يجب أن تبقى طبقة واحدة على الأقل'), true)
    return false
  }
  if (count && !(await confirmDelete(tr(`Delete layer “${id}”?`, `حذف الطبقة «${id}»؟`), tr(`Its ${count} elements are deleted with it.`, `سيتم حذف عناصرها (${count}) معها.`)))) return false
  return !!attempt(() => { doc.edit('deleteLayer', { layer: id }); return true })
}

/** Every layer: show or hide it, show it alone, and more in its menu. `current` is the one new lines are drawn on */
export function LayerRows({ doc, record, current, onCurrent }: { doc: DrawingDoc; record?: boolean; current?: string; onCurrent?: (id: string) => void }) {
  void doc.rev.value
  const counts = new Map<string, number>()
  for (const e of doc.d.entities) counts.set(e.layer, (counts.get(e.layer) ?? 0) + 1)
  const alone = (id: string) => doc.d.layers.every((l) => l.visible === (l.id === id))
  const menu = (e: MouseEvent, id: string) => {
    const anchor = e
    openMenu(e, [
      onCurrent && { label: tr('Draw on it', 'الرسم عليها'), icon: 'draw', selected: id === current, action: () => onCurrent(id) },
      { label: tr('Show this one only', 'إظهار هذه فقط'), icon: 'only', action: () => showOnlyLayer(doc, id) },
      { label: tr('Hide this one only', 'إخفاء هذه فقط'), icon: 'eyeOff', action: () => hideOnlyLayer(doc, id) },
      { label: tr('Move into another layer…', 'نقل إلى طبقة أخرى…'), icon: 'merge', action: () => moveLayer(doc, id, anchor, (to) => { if (id === current) onCurrent?.(to) }) },
      { label: tr('Rename', 'إعادة تسمية'), icon: 'pencil', action: () => void renameLayer(doc, id).then((name) => { if (name && id === current) onCurrent?.(name) }) },
      { label: tr('Delete', 'حذف'), icon: 'trash', danger: true, action: () => void deleteLayer(doc, id) },
    ])
  }
  return <>{doc.d.layers.map((l) => (
    <div class={cls('layerrow', !l.visible && 'off', l.id === current && 'current')} key={l.id}>
      <IconButton icon={l.visible ? 'eye' : 'eyeOff'} label={l.visible ? tr('Hide', 'إخفاء') : tr('Show', 'إظهار')} onClick={() => setLayerVisible(doc, l.id, !l.visible, record)} size={19} />
      <button class="name" onClick={() => (onCurrent ? onCurrent(l.id) : setLayerVisible(doc, l.id, !l.visible, record))}><span class="swatch" style={{ background: doc.color(l.id) }} /><span class="grow"><bdi>{l.id}</bdi></span><small class="num">{counts.get(l.id) ?? 0}</small></button>
      <button class={cls('chip', 'small', alone(l.id) && 'on')} onClick={() => (alone(l.id) ? setLayerVisible(doc, null, true, record) : showOnlyLayer(doc, l.id))}>{tr('Only', 'فقط')}</button>
      <IconButton icon="more" label={tr('More', 'المزيد')} onClick={(e) => menu(e, l.id)} size={19} />
    </div>
  ))}</>
}

function LayersSheet({ doc, close, picture, onPicture, record }: { doc: DrawingDoc; close: () => void; picture?: boolean; onPicture?: (v: boolean) => void; record?: boolean }) {
  const [shown, setShown] = useState(picture ?? true)
  return (
    <Sheet title={tr('Layers', 'الطبقات')} close={close} left={<button class="textbtn" onClick={() => setLayerVisible(doc, null, true, record)}>{tr('Show all', 'إظهار الكل')}</button>}
      right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      {doc.underlay && onPicture && <Section><Toggle label={tr('Picture under the lines', 'الصورة تحت الخطوط')} value={shown} onChange={(v) => { setShown(v); onPicture(v) }} /></Section>}
      <Section title={tr('Layers', 'الطبقات')} footer={tr('Hidden layers are left out of measuring and of the PDF and image exports.', 'الطبقات المخفية لا تُستخدم في القياس ولا تظهر في تصدير PDF والصورة.')}>
        <LayerRows doc={doc} record={record} />
      </Section>
    </Sheet>
  )
}

const unitMetres: [string, number][] = [['mm', 0.001], ['cm', 0.01], ['m', 1], ['inch', 0.0254], ['ft', 0.3048]]

function openScale(doc: DrawingDoc, pickPoints: () => void) {
  const setScale = (metresPerUnit: number, scaleSource: Drawing['scaleSource'], paperScale?: number) =>
    attempt(() => doc.set({ ...doc.d, metresPerUnit, scaleSource, paperScale }))
  openSheet((close) => (
    <Sheet title={tr('Scale', 'المقياس')} close={close} left={<span />} right={<button class="textbtn bold" onClick={close}>{tr('Done', 'تم')}</button>}>
      <Section title={tr('Now', 'الحالي')}><Row label={<b>{doc.open.scaleText}</b>} /></Section>
      <Section footer={tr('The most reliable way: tap the ends of a wall or a dimension line and type its real length.', 'أدق طريقة: اضغط طرفي حائط أو خط أبعاد واكتب طوله الحقيقي.')}>
        <Row icon="pointer" label={tr('Pick two points of known distance', 'اختر نقطتين بينهما مسافة معروفة')} onClick={() => { close(); pickPoints() }} />
      </Section>
      {(doc.d.source === 'pdf' || doc.d.source === 'scan') && (
        <Section title={tr('Printed scale of the PDF', 'مقياس الرسم المطبوع في ملف PDF')} footer={tr('Only when the PDF is at its real paper size.', 'فقط إذا كان ملف PDF بمقاس الورق الحقيقي.')}>
          <div class="pad hrow">
            {[20, 25, 50, 75, 100, 125, 150, 200, 250, 500, 1000].map((p) => <button class={cls('chip', doc.d.paperScale === p && 'on')} dir="ltr" onClick={() => { setScale((0.0254 / 72) * p, 'paperScale', p); close() }}>1:{p}</button>)}
          </div>
        </Section>
      )}
      {doc.d.source === 'dxf' && (
        <Section title={tr('Drawing units', 'وحدات الرسم')}>
          <div class="pad hrow">
            {unitMetres.map(([n, v]) => <button class={cls('chip', Math.abs((doc.d.metresPerUnit ?? 0) - v) < v * 1e-6 && 'on')} onClick={() => { setScale(v, 'fileUnits'); close() }}>{n}</button>)}
          </div>
        </Section>
      )}
    </Sheet>
  ))
}

// MARK: - Export

const saved = () => toast(tr('Saved to your downloads', 'تم الحفظ في التنزيلات'))
const exporting = tr('Exporting…', 'جاري التصدير…')

const exportDXF = (doc: DrawingDoc) => busy(exporting, () => {
  call('drawing.open', { drawing: doc.d })
  saveFile(callBytes('drawing.dxf'), `${stampFor(doc.d).fileBase}.dxf`, 'application/dxf')
  saved()
})

const exportPDF = (doc: DrawingDoc) => busy(exporting, async () => {
  const { drawingPDF } = await import('./pdf')
  const d = doc.d, stamp = stampFor(d)
  const layers = d.layers.map((l) => ({ id: l.id, color: doc.color(l.id), visible: l.visible }))
  saveFile(await drawingPDF(d.name, layers, shapesOf(d), doc.open.bounds ?? [0, 0, 1, 1], d.metresPerUnit, doc.open.scaleText, stamp), `${stamp.fileBase}.pdf`, 'application/pdf')
  saved()
})

const exportPNG = (doc: DrawingDoc) => busy(exporting, async () => {
  const [x0, y0, x1, y1] = doc.open.bounds ?? [0, 0, 1, 1], stamp = stampFor(doc.d)
  const width = 3000, margin = 60, band = 70
  const height = Math.round(Math.min(12000, (width - 2 * margin) * (Math.max(y1 - y0, 1e-9) / Math.max(x1 - x0, 1e-9)) + 2 * margin + band))
  const canvas = document.createElement('canvas')
  canvas.width = width
  canvas.height = height
  const ctx = canvas.getContext('2d')!
  ctx.fillStyle = '#fff'
  ctx.fillRect(0, 0, width, height)
  const v = fitView(doc.open.bounds, width, height - band, margin)
  v.y -= band / 2 / v.s
  drawDrawing(ctx, 1, width, height, v, doc.open, doc.paths, { underlay: doc.underlay, opacity: 0.35, lineWidth: 2 })
  ctx.setTransform(1, 0, 0, 1, 0, 0)
  ctx.font = '26px "Segoe UI", -apple-system, sans-serif'
  ctx.fillStyle = '#555'
  ctx.textAlign = 'center'
  ctx.fillText(stamp.line, width / 2, height - band / 2)
  const blob = await new Promise<Blob | null>((r) => canvas.toBlob(r, 'image/png'))
  if (!blob) throw new Error(tr('The picture could not be made', 'تعذّر إنشاء الصورة'))
  saveFile(blob, `${stamp.fileBase}.png`)
  saved()
})
