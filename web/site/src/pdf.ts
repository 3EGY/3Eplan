// Layered PDF (optional content groups), as ThreeEPlan/Export/LayeredPDF: every CAD layer can be shown or hidden in the
// reader. Text is drawn as outlines, so Arabic prints correctly. Loaded only when a PDF is made.
import fontkit from '@pdf-lib/fontkit'
import bidiFactory from 'bidi-js'
import boldURL from 'vazirmatn/fonts/ttf/Vazirmatn-Bold.ttf?url'
import regularURL from 'vazirmatn/fonts/ttf/Vazirmatn-Regular.ttf?url'
import { isArabic, tr } from './i18n'
import type { LayerInfo, Shape, Vec2 } from './model'

const W = 1190.55, H = 841.89 // A3 landscape
const margin = 28, headerHeight = 62, footerHeight = 24
const area = { x: margin + 16, y: margin + footerHeight + 14, w: W - 2 * margin - 32, h: H - 2 * margin - headerHeight - footerHeight - 28 }
type RGB = [number, number, number]
const brand: RGB = [0.11, 0.36, 0.72], ink: RGB = [0.1, 0.1, 0.12], muted: RGB = [0.4, 0.42, 0.46]

export interface Stamp { line: string; app: string; project: string; created: string; exported: string; createdLine: string; exportLine: string; fileBase: string }

// MARK: - Text as outlines

interface Outline { commands: { command: string; args: number[] }[]; x: number; y: number }
interface Face { unitsPerEm: number; ascent: number; descent: number; layout(s: string, features: unknown, script: string, language: undefined, direction: string): { glyphs: any[]; positions: any[] } }
let faces: { regular: Face; bold: Face } | null = null
let bidi: any

export async function loadFonts() {
  if (faces) return
  const load = async (url: string) => fontkit.create(new Uint8Array(await (await fetch(url)).arrayBuffer()) as any) as unknown as Face
  const [regular, bold] = await Promise.all([load(regularURL), load(boldURL)])
  bidi = (bidiFactory as any)()
  faces = { regular, bold }
}

/** A line of text in the order it is seen, its letters joined: outlines at 1 unit = 1 em/unitsPerEm */
const shaped = new Map<string, { outlines: Outline[]; width: number; face: Face }>()
function shape(value: string, bold: boolean) {
  const key = (bold ? 'b' : 'r') + value
  const known = shaped.get(key)
  if (known) return known
  const face = bold ? faces!.bold : faces!.regular
  const levels = bidi.getEmbeddingLevels(value)
  const order: number[] = bidi.getReorderedIndices(value, levels)
  // Runs of one direction, left to right as seen
  const runs: { from: number; to: number; rtl: boolean }[] = []
  for (const i of order) {
    const rtl = levels.levels[i] % 2 === 1, last = runs[runs.length - 1]
    if (last && last.rtl === rtl && (rtl ? i === last.from - 1 : i === last.to + 1)) {
      if (rtl) last.from = i
      else last.to = i
    } else runs.push({ from: i, to: i, rtl })
  }
  const outlines: Outline[] = []
  let x = 0
  for (const run of runs) {
    let s = value.slice(run.from, run.to + 1)
    if (run.rtl) s = [...s].map((c) => bidi.getMirroredCharacter(c) ?? c).join('')
    const g = face.layout(s, undefined, run.rtl ? 'arab' : 'latn', undefined, run.rtl ? 'rtl' : 'ltr')
    g.glyphs.forEach((glyph, i) => {
      const p = g.positions[i]
      if (glyph.id !== 0) outlines.push({ commands: glyph.path.commands, x: x + (p.xOffset ?? 0), y: p.yOffset ?? 0 })
      x += p.xAdvance
    })
  }
  const out = { outlines, width: x, face }
  if (shaped.size > 4000) shaped.clear()
  shaped.set(key, out)
  return out
}

// MARK: - Content streams

const n = (v: number) => (Number.isFinite(v) ? String(+v.toFixed(2)) : '0')
const rgb = (c: RGB) => c.map((v) => n(v)).join(' ')
const fromHex = (h: string): RGB => [1, 3, 5].map((i) => parseInt(h.slice(i, i + 2), 16) / 255) as RGB
const tint = (c: RGB, a: number): RGB => c.map((v) => 1 - (1 - v) * a) as RGB

class Commands {
  parts: string[] = []
  raw(s: string) { this.parts.push(s) }
  line(a: Vec2, b: Vec2, color: RGB, width: number) {
    this.raw(`q ${rgb(color)} RG ${n(width)} w 1 J 1 j ${n(a.x)} ${n(a.y)} m ${n(b.x)} ${n(b.y)} l S Q\n`)
  }
  rect(x: number, y: number, w: number, h: number, color: RGB, width: number) {
    this.raw(`q ${rgb(color)} RG ${n(width)} w ${n(x)} ${n(y)} ${n(w)} ${n(h)} re S Q\n`)
  }
  path(points: Vec2[], closed: boolean, stroke: RGB, fill: RGB | null, width: number) {
    if (points.length < 2) return
    const s = points.map((p, i) => `${n(p.x)} ${n(p.y)} ${i ? 'l' : 'm'}`).join(' ')
    this.raw(`q ${rgb(stroke)} RG ${fill ? rgb(fill) + ' rg ' : ''}${n(width)} w 1 J 1 j ${s}${closed ? (fill ? ' h B Q' : ' h S Q') : ' S Q'}\n`)
  }
  circle(c: Vec2, r: number, stroke: RGB, fill: RGB | null, width: number) {
    if (!(r > 0)) return
    const k = r * 0.55228475, p = (x: number, y: number) => `${n(c.x + x)} ${n(c.y + y)}`
    this.raw(`q ${rgb(stroke)} RG ${fill ? rgb(fill) + ' rg ' : ''}${n(width)} w ${p(r, 0)} m ${p(r, k)} ${p(k, r)} ${p(0, r)} c ${p(-k, r)} ${p(-r, k)} ${p(-r, 0)} c ${p(-r, -k)} ${p(-k, -r)} ${p(0, -r)} c ${p(k, -r)} ${p(r, -k)} ${p(r, 0)} c ${fill ? 'B' : 'S'} Q\n`)
  }
  /** Align −1 left, 0 centre, 1 right */
  text(value: string, at: Vec2, size: number, color: RGB, align: number, bold = false, rotation = 0) {
    if (!value || !(size > 0)) return
    const { outlines, width, face } = shape(value, bold)
    const k = size / face.unitsPerEm, cos = Math.cos(rotation), sin = Math.sin(rotation)
    const dx = align < 0 ? 0 : align > 0 ? -width * k : (-width * k) / 2
    const dy = -size * 0.34
    const out: string[] = []
    for (const g of outlines) {
      const pt = (x: number, y: number): [number, number] => {
        const px = dx + (g.x + x) * k, py = dy + (g.y + y) * k
        return [at.x + px * cos - py * sin, at.y + px * sin + py * cos]
      }
      let cx = 0, cy = 0
      for (const { command, args: a } of g.commands) {
        if (command === 'moveTo' || command === 'lineTo') {
          const [x, y] = pt(a[0], a[1])
          out.push(`${n(x)} ${n(y)} ${command === 'moveTo' ? 'm' : 'l'}`)
          cx = x
          cy = y
        } else if (command === 'quadraticCurveTo') {
          const [qx, qy] = pt(a[0], a[1]), [x, y] = pt(a[2], a[3])
          out.push(`${n(cx + ((qx - cx) * 2) / 3)} ${n(cy + ((qy - cy) * 2) / 3)} ${n(x + ((qx - x) * 2) / 3)} ${n(y + ((qy - y) * 2) / 3)} ${n(x)} ${n(y)} c`)
          cx = x
          cy = y
        } else if (command === 'bezierCurveTo') {
          const [ax, ay] = pt(a[0], a[1]), [bx, by] = pt(a[2], a[3]), [x, y] = pt(a[4], a[5])
          out.push(`${n(ax)} ${n(ay)} ${n(bx)} ${n(by)} ${n(x)} ${n(y)} c`)
          cx = x
          cy = y
        } else if (command === 'closePath') out.push('h')
      }
    }
    if (out.length) this.raw(`q ${rgb(color)} rg\n${out.join('\n')}\nf Q\n`)
  }
}

// MARK: - Page layout

interface Fit { s: number; pt: (x: number, y: number) => Vec2; scaleText: string }
function makeFit(b: number[]): Fit {
  const w = Math.max(b[2] - b[0], 0.5), h = Math.max(b[3] - b[1], 0.5)
  const s = Math.min(area.w / w, area.h / h)
  const ox = area.x + (area.w - w * s) / 2, oy = area.y + (area.h - h * s) / 2
  const exact = 1000 / (s * 0.352778)
  const nice = [10, 20, 25, 50, 75, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000].reduce((a, c) => (Math.abs(c - exact) < Math.abs(a - exact) ? c : a))
  return { s, pt: (x, y) => ({ x: ox + (x - b[0]) * s, y: oy + (y - b[1]) * s }), scaleText: `≈ 1:${nice} (A3)` }
}

function frame(c: Commands, stamp: Stamp, title: string, page: number, count: number, scale: string | null, units?: string) {
  c.rect(margin, margin, W - 2 * margin, H - 2 * margin, ink, 1.2)
  const band = H - margin - headerHeight
  c.line({ x: margin, y: band }, { x: W - margin, y: band }, ink, 0.8)
  c.line({ x: margin, y: margin + footerHeight }, { x: W - margin, y: margin + footerHeight }, muted, 0.5)
  const lead = isArabic ? W - margin - 14 : margin + 14, trail = isArabic ? margin + 14 : W - margin - 14
  const la = isArabic ? 1 : -1, ta = -la
  c.text('3Eplan', { x: lead, y: band + 38 }, 24, brand, la, true)
  c.text(stamp.exportLine, { x: lead, y: band + 14 }, 9, muted, la)
  c.text(stamp.project, { x: W / 2, y: band + 40 }, 17, ink, 0, true)
  c.text(title, { x: W / 2, y: band + 17 }, 11, muted, 0)
  c.text(stamp.createdLine, { x: trail, y: band + 44 }, 9, muted, ta)
  c.text((units ?? tr('Units: mm', 'الوحدات: مم')) + (scale ? '  ·  ' + tr('Scale ', 'المقياس ') + scale : ''), { x: trail, y: band + 29 }, 9, muted, ta)
  c.text(tr(`Page ${page} of ${count}`, `صفحة ${page} من ${count}`), { x: trail, y: band + 14 }, 9, ink, ta, true)
  c.text(stamp.line, { x: lead, y: margin + 12 }, 8, muted, la)
  c.text(tr('Layers can be shown or hidden from the PDF reader’s layers panel', 'يمكن إظهار الطبقات وإخفاؤها من لوحة الطبقات في قارئ PDF'), { x: trail, y: margin + 12 }, 8, muted, ta)
}

function scaleBar(c: Commands, fit: Fit) {
  if (fit.s <= 8 || fit.s >= area.w / 2) return
  const x = area.x + area.w - fit.s, y = area.y - 6
  c.line({ x, y }, { x: x + fit.s, y }, ink, 1.6)
  for (const px of [x, x + fit.s]) c.line({ x: px, y: y - 3 }, { x: px, y: y + 3 }, ink, 0.8)
  c.text(tr('1 m', '1 م'), { x: x + fit.s / 2, y: y + 8 }, 8, ink, 0)
}

function drawShapes(c: Commands, shapes: Shape[], layer: LayerInfo, fit: Fit) {
  const color = fromHex(layer.color), fill = tint(color, layer.fill)
  const width = layer.lineWeight ? Math.max(0.3, (layer.lineWeight / 100) * 2.835 * 0.8) : 0.5
  for (const s of shapes) {
    const v = s as number[]
    switch (s[0]) {
      case 'l': c.line(fit.pt(v[1], v[2]), fit.pt(v[3], v[4]), color, width); break
      case 'p': {
        const pts: Vec2[] = []
        for (let i = 3; i + 1 < v.length; i += 2) pts.push(fit.pt(v[i], v[i + 1]))
        c.path(pts, !!v[1], color, v[2] && v[1] && layer.fill > 0 ? fill : null, width)
        break
      }
      case 'c': c.circle(fit.pt(v[1], v[2]), v[3] * fit.s, color, v[4] ? (layer.fill > 0 ? fill : [1, 1, 1]) : null, width); break
      case 'a': {
        let end = v[5]
        while (end <= v[4]) end += 360
        const steps = Math.max(8, Math.floor((end - v[4]) / 6))
        const pts = Array.from({ length: steps + 1 }, (_, i) => {
          const a = ((v[4] + ((end - v[4]) * i) / steps) * Math.PI) / 180
          return fit.pt(v[1] + Math.cos(a) * v[3], v[2] + Math.sin(a) * v[3])
        })
        c.path(pts, false, color, null, width)
        break
      }
      case 't': c.text(String(s[1]), fit.pt(v[2], v[3]), Math.min(Math.max(v[4] * fit.s, 3.4), 26), color, v[6], false, (v[5] * Math.PI) / 180); break
    }
  }
}

function layerIndex(c: Commands, layers: LayerInfo[], shapes: Record<string, Shape[]>) {
  const columns = layers.length > 40 ? 2 : 1, per = Math.ceil(layers.length / columns)
  const cw = area.w / columns, row = Math.min(15, (area.h - 30) / Math.max(per, 1))
  for (let col = 0; col < columns; col++) {
    const x = isArabic ? area.x + area.w - (col + 1) * cw : area.x + col * cw
    let y = area.y + area.h - 10
    for (const [t, dx] of [[tr('CAD layer', 'طبقة CAD'), 30], [tr('Content', 'المحتوى'), 150], [tr('Objects', 'العناصر'), cw - 60]] as [string, number][]) c.text(t, { x: x + dx, y }, 9, ink, -1, true)
    y -= row + 4
    for (const l of layers.slice(col * per, (col + 1) * per)) {
      const count = shapes[l.id]?.length ?? 0, color = fromHex(l.color)
      c.path([{ x: x + 8, y: y - 4 }, { x: x + 22, y: y - 4 }, { x: x + 22, y: y + 4 }, { x: x + 8, y: y + 4 }], true, color, color, 0.5)
      c.text(l.id, { x: x + 30, y }, 8.5, ink, -1, true)
      c.text(l.trade ? l.title : `${l.section} – ${l.title}`, { x: x + 150, y }, 8.5, count ? ink : muted, -1)
      c.text(count ? String(count) : '—', { x: x + cw - 60, y }, 8.5, count ? ink : muted, -1)
      y -= row
    }
  }
  c.text(tr(`${layers.length} layers · the same layers are in the DXF file`, `${layers.length} طبقة · الطبقات نفسها موجودة في ملف DXF`), { x: area.x + area.w / 2, y: area.y + 4 }, 9, muted, 0)
}

// MARK: - The file

const pdfText = (s: string) => '<FEFF' + Array.from({ length: s.length }, (_, i) => s.charCodeAt(i).toString(16).toUpperCase().padStart(4, '0')).join('') + '>'
const bytesOf = (s: string) => new TextEncoder().encode(s)
async function deflate(s: string): Promise<Uint8Array> {
  const stream = new Blob([s]).stream().pipeThrough(new CompressionStream('deflate'))
  return new Uint8Array(await new Response(stream).arrayBuffer())
}

interface PageIn { content: Commands }
async function assemble(pages: PageIn[], layers: { id: string; name: string; section?: string; shown: boolean }[], title: string, stamp: Stamp): Promise<Uint8Array> {
  const first = 3 + layers.length, info = first + pages.length * 2
  const objects: (string | Uint8Array[])[] = []
  const ocg = (i: number) => `${3 + i} 0 R`
  const refs = layers.map((_, i) => ocg(i)).join(' ')
  const list = (on: boolean) => layers.flatMap((l, i) => (l.shown === on ? [ocg(i)] : [])).join(' ')
  let order = refs
  if (layers.some((l) => l.section)) {
    const sections = [...new Set(layers.map((l) => l.section ?? ''))]
    order = sections.map((s) => `[${pdfText(s)} ${layers.flatMap((l, i) => ((l.section ?? '') === s ? [ocg(i)] : [])).join(' ')}]`).join(' ')
  }
  objects[1] = `<< /Type /Catalog /Pages 2 0 R /PageMode /UseOC /OCProperties << /OCGs [${refs}] /D << /Name ${pdfText(title)} /BaseState /ON /ON [${list(true)}] /OFF [${list(false)}] /Order [${order}] /RBGroups [] /Locked [] /AS [ << /Event /View /Category [/View] /OCGs [${refs}] >> << /Event /Print /Category [/Print] /OCGs [${refs}] >> ] >> >> >>`
  objects[2] = `<< /Type /Pages /Kids [${pages.map((_, i) => `${first + i * 2} 0 R`).join(' ')}] /Count ${pages.length} >>`
  layers.forEach((l, i) => {
    const state = l.shown ? 'ON' : 'OFF'
    objects[3 + i] = `<< /Type /OCG /Name ${pdfText(l.name)} /Intent [/View /Design] /Usage << /View << /ViewState /${state} >> /Print << /PrintState /${state} >> /Export << /ExportState /${state} >> >> >>`
  })
  const properties = layers.map((_, i) => `/L${i + 1} ${ocg(i)}`).join(' ')
  for (let i = 0; i < pages.length; i++) {
    const id = first + i * 2
    objects[id] = `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${W} ${H}] /Resources << /ProcSet [/PDF] /Properties << ${properties} >> >> /Contents ${id + 1} 0 R >>`
    const packed = await deflate(pages[i].content.parts.join(''))
    objects[id + 1] = [bytesOf(`<< /Length ${packed.length} /Filter /FlateDecode >>\nstream\n`), packed, bytesOf('\nendstream')]
  }
  const date = 'D:' + new Date().toISOString().replace(/[-:T]|\.\d+/g, '')
  objects[info] = `<< /Title ${pdfText(title)} /Author (3Eplan) /Subject ${pdfText(stamp.exportLine)} /Keywords ${pdfText(`3Eplan; ${title}; ` + tr('layers', 'طبقات'))} /Creator ${pdfText(stamp.app)} /Producer (3Eplan layered PDF) /CreationDate (${date}) /ModDate (${date}) >>`

  const chunks: Uint8Array[] = []
  let size = 0
  const put = (b: Uint8Array) => { chunks.push(b); size += b.length }
  put(bytesOf('%PDF-1.7\n%'))
  put(new Uint8Array([0xe2, 0xe3, 0xcf, 0xd3, 0x0a]))
  const offsets: number[] = []
  for (let id = 1; id < objects.length; id++) {
    offsets[id] = size
    put(bytesOf(`${id} 0 obj\n`))
    const o = objects[id]
    if (typeof o === 'string') put(bytesOf(o))
    else o.forEach(put)
    put(bytesOf('\nendobj\n'))
  }
  const xref = size
  put(bytesOf(`xref\n0 ${objects.length}\n0000000000 65535 f \n` + objects.slice(1).map((_, i) => `${String(offsets[i + 1]).padStart(10, '0')} 00000 n \n`).join('')))
  put(bytesOf(`trailer\n<< /Size ${objects.length} /Root 1 0 R /Info ${info} 0 R >>\nstartxref\n${xref}\n%%EOF\n`))
  return new Uint8Array(await new Blob(chunks as BlobPart[]).arrayBuffer())
}

// MARK: - A project

export interface ProjectDrawing { layers: LayerInfo[]; shapes: Record<string, Shape[]>; bounds: number[]; stamp: Stamp }

/** All layers, then a page per trade (architecture and that trade), then the layers index */
export async function projectPDF(d: ProjectDrawing, trades: { id: string; title: string }[]): Promise<Uint8Array> {
  await loadFonts()
  const used = trades.filter((t) => d.layers.some((l) => l.trade === t.id && d.shapes[l.id]?.length))
  const architecture = d.layers.filter((l) => !l.trade)
  const sheets = [{ title: tr('All layers', 'جميع الطبقات'), layers: d.layers }, ...used.map((t) => ({ title: t.title, layers: [...architecture, ...d.layers.filter((l) => l.trade === t.id)] }))]
  const count = sheets.length + 1
  const fit = makeFit(d.bounds)
  const pages: PageIn[] = sheets.map((sheet, i) => {
    const c = new Commands()
    frame(c, d.stamp, sheet.title, i + 1, count, fit.scaleText)
    scaleBar(c, fit)
    for (const l of sheet.layers) {
      c.raw(`/OC /L${d.layers.indexOf(l) + 1} BDC\n`)
      drawShapes(c, d.shapes[l.id] ?? [], l, fit)
      c.raw('EMC\n')
    }
    return { content: c }
  })
  const index = new Commands()
  frame(index, d.stamp, tr('Layers index', 'فهرس الطبقات'), count, count, null)
  layerIndex(index, d.layers, d.shapes)
  pages.push({ content: index })
  return assemble(pages, d.layers.map((l) => ({ id: l.id, name: `${l.id} – ${l.title}`, section: l.section, shown: true })), d.stamp.project, d.stamp)
}

/** An opened drawing as one page; each of its layers is a PDF layer */
export async function drawingPDF(name: string, layers: { id: string; color: string; visible: boolean }[], shapes: Record<string, Shape[]>, bounds: number[], metresPerUnit: number | undefined, units: string, stamp: Stamp): Promise<Uint8Array> {
  await loadFonts()
  const fit = makeFit(bounds), c = new Commands()
  const scale = metresPerUnit ? `≈ 1:${Math.round(metresPerUnit / fit.s / (0.0254 / 72))}` : null
  frame(c, { ...stamp, project: name }, name, 1, 1, scale, units)
  layers.forEach((l, i) => {
    c.raw(`/OC /L${i + 1} BDC\n`)
    drawShapes(c, shapes[l.id] ?? [], { id: l.id, color: l.color, lineWeight: 0, fill: 0 } as LayerInfo, fit)
    c.raw('EMC\n')
  })
  return assemble([{ content: c }], layers.map((l) => ({ id: l.id, name: l.id, shown: l.visible })), name, stamp)
}
