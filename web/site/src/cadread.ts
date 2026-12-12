// Reading PDF pages and pictures into drawings (as DrawingSources in the app)
import * as pdfjs from 'pdfjs-dist'
import workerURL from 'pdfjs-dist/build/pdf.worker.min.mjs?url'
import type { Answer, CADLayer, Drawing, Entity, Opened } from './cad'
import { call, callWithBytes } from './core'
import { tr } from './i18n'
import { now, uuid } from './model'

pdfjs.GlobalWorkerOptions.workerSrc = workerURL

export type PDFDocument = pdfjs.PDFDocumentProxy
const folder = (name: string) => new URL(`./pdfjs/${name}/`, document.baseURI).href

export const openPDF = (bytes: Uint8Array): Promise<PDFDocument> =>
  pdfjs.getDocument({ data: bytes, wasmUrl: folder('wasm'), cMapUrl: folder('cmaps'), cMapPacked: true, standardFontDataUrl: folder('standard_fonts') }).promise

type Matrix = [number, number, number, number, number, number]
/** a, then b */
const times = (a: Matrix | number[], b: Matrix): Matrix => [
  a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3],
  a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3],
  a[4] * b[0] + a[5] * b[2] + b[4], a[4] * b[1] + a[5] * b[3] + b[5],
]

const plain = '0'
const pointLimit = 800_000
const aciColors: [number, number[]][] = [[1, [0.85, 0.1, 0.1]], [2, [0.75, 0.62, 0]], [3, [0.05, 0.6, 0.15]], [4, [0, 0.58, 0.65]], [5, [0.1, 0.25, 0.85]], [6, [0.75, 0.1, 0.7]]]
/** The AutoCAD colour nearest to a colour on paper */
function aciOf(hex: string): number {
  const c = [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255)
  if (c.some((v) => Number.isNaN(v))) return 7
  if (Math.max(...c) - Math.min(...c) < 0.15) {
    const level = (c[0] + c[1] + c[2]) / 3
    return level < 0.35 ? 7 : level < 0.6 ? 8 : 9
  }
  let best = 7, distance = Infinity
  for (const [aci, p] of aciColors) {
    const gap = p.reduce((s, v, i) => s + (v - c[i]) ** 2, 0)
    if (gap < distance) {
      distance = gap
      best = aci
    }
  }
  return best
}

/** Every line drawn on the page, on the PDF's own layers; points are 1/72 inch, y up */
export async function readPage(pdf: PDFDocument, number: number, name: string): Promise<{ drawing: Drawing; images: number }> {
  const page = await pdf.getPage(number)
  const viewport = page.getViewport({ scale: 1 })
  const [list, config] = await Promise.all([page.getOperatorList({ annotationMode: pdfjs.AnnotationMode.DISABLE }), pdf.getOptionalContentConfig()])
  const { OPS } = pdfjs
  const painted = new Set<number>([OPS.stroke, OPS.closeStroke, OPS.fill, OPS.eoFill, OPS.fillStroke, OPS.eoFillStroke, OPS.closeFillStroke, OPS.closeEOFillStroke])
  const images = new Set<number>([OPS.paintImageXObject, OPS.paintInlineImageXObject, OPS.paintImageMaskXObject, OPS.paintImageXObjectRepeat, OPS.paintImageMaskXObjectRepeat, OPS.paintImageMaskXObjectGroup, OPS.paintInlineImageXObjectGroup])

  const titles = new Map<string, string>(), hidden = new Set<string>(), order: string[] = []
  for (const [id, group] of config ?? []) {
    const title = String(group.name ?? '').trim() || id
    titles.set(id, title)
    if (!order.includes(title)) order.push(title)
    if (!group.visible) hidden.add(title)
  }
  const layerOf = (props: any): string | null => {
    const id = props?.id ?? props?.ids?.[0]
    return id === undefined ? null : titles.get(id) ?? null
  }

  // The page turned upright, y up
  const t = viewport.transform as Matrix
  let ctm: Matrix = [t[0], -t[1], t[2], -t[3], t[4], viewport.height - t[5]]
  let stroke = '#000000', fill = '#000000'
  const stack: { ctm: Matrix; stroke: string; fill: string }[] = []
  const marks: (string | null)[] = []
  const colors = new Map<string, string>(), used: string[] = []
  const entities: Entity[] = []
  let count = 0, pictures = 0

  const emit = (pts: number[], closed: boolean, layer: string) => {
    const out: number[] = []
    for (let i = 0; i + 1 < pts.length; i += 2) {
      const x = ctm[0] * pts[i] + ctm[2] * pts[i + 1] + ctm[4], y = ctm[1] * pts[i] + ctm[3] * pts[i + 1] + ctm[5]
      const n = out.length
      if (n && Math.hypot(out[n - 2] - x, out[n - 1] - y) < 1e-6) continue
      out.push(x, y)
    }
    if (out.length < 4 || count >= pointLimit) return
    count += out.length / 2
    if (!used.includes(layer)) used.push(layer)
    entities.push(out.length === 4 && !closed ? { kind: 'line', layer, points: out } : { kind: 'polyline', layer, points: out, ...(closed ? { closed: true } : {}) })
  }

  for (let i = 0; i < list.fnArray.length; i++) {
    const fn = list.fnArray[i], args = list.argsArray[i] as any
    if (fn === OPS.save) stack.push({ ctm, stroke, fill })
    else if (fn === OPS.restore) {
      const s = stack.pop()
      if (s) ({ ctm, stroke, fill } = s)
    } else if (fn === OPS.transform) ctm = times(args, ctm)
    else if (fn === OPS.paintFormXObjectBegin) {
      stack.push({ ctm, stroke, fill })
      if (args[0]) ctm = times(args[0], ctm)
    } else if (fn === OPS.paintFormXObjectEnd) {
      const s = stack.pop()
      if (s) ({ ctm, stroke, fill } = s)
    } else if (fn === OPS.setStrokeRGBColor) stroke = String(args[0])
    else if (fn === OPS.setFillRGBColor) fill = String(args[0])
    else if (fn === OPS.beginMarkedContent) marks.push(null)
    else if (fn === OPS.beginMarkedContentProps) marks.push(args[0] === 'OC' ? layerOf(args[1]) : null)
    else if (fn === OPS.endMarkedContent) marks.pop()
    else if (images.has(fn)) pictures++
    else if (fn === OPS.constructPath && painted.has(args[0]) && args[1]?.[0]) {
      const data = args[1][0] as Float32Array
      let layer = plain
      for (let k = marks.length - 1; k >= 0; k--) {
        if (marks[k]) {
          layer = marks[k]!
          break
        }
      }
      if (!colors.has(layer)) colors.set(layer, args[0] === OPS.fill || args[0] === OPS.eoFill ? fill : stroke)
      let pts: number[] = [], x = 0, y = 0, sx = 0, sy = 0
      const flush = (closed: boolean) => {
        if (pts.length >= 4) emit(pts, closed, layer)
        pts = []
      }
      const from = () => { if (!pts.length) pts.push(x, y) }
      const curve = (x1: number, y1: number, x2: number, y2: number, x3: number, y3: number) => {
        from()
        for (let k = 1; k <= 8; k++) {
          const u = k / 8, m = 1 - u, a = m * m * m, b = 3 * m * m * u, c = 3 * m * u * u, d = u * u * u
          pts.push(a * x + b * x1 + c * x2 + d * x3, a * y + b * y1 + c * y2 + d * y3)
        }
        x = x3
        y = y3
      }
      for (let k = 0; k < data.length;) {
        switch (data[k++]) {
          case 0:
            flush(false)
            x = sx = data[k++]
            y = sy = data[k++]
            pts = [x, y]
            break
          case 1:
            from()
            x = data[k++]
            y = data[k++]
            pts.push(x, y)
            break
          case 2:
            curve(data[k], data[k + 1], data[k + 2], data[k + 3], data[k + 4], data[k + 5])
            k += 6
            break
          case 3: {
            const [qx, qy, ex, ey] = [data[k], data[k + 1], data[k + 2], data[k + 3]]
            curve(x + (2 / 3) * (qx - x), y + (2 / 3) * (qy - y), ex + (2 / 3) * (qx - ex), ey + (2 / 3) * (qy - ey), ex, ey)
            k += 4
            break
          }
          case 4:
            flush(true)
            x = sx
            y = sy
            break
          default:
            k = data.length
        }
      }
      flush(false)
    }
  }

  const ids = order.filter((o) => used.includes(o))
  for (const u of used) if (!ids.includes(u)) ids.push(u)
  if (!ids.length) ids.push(plain)
  const layers: CADLayer[] = ids.map((id) => ({ id, aci: aciOf(colors.get(id) ?? '#000000'), visible: !hidden.has(id) }))
  const at = now()
  return {
    drawing: { id: uuid(), name, source: 'pdf', createdAt: at, updatedAt: at, layers, entities, detail: tr(`Page ${number}`, `صفحة ${number}`) },
    images: pictures,
  }
}

// MARK: - Pictures

export interface Picture { canvas: HTMLCanvasElement; grey: Uint8Array; unitsPerPixel: number }

function greyOf(canvas: HTMLCanvasElement): Uint8Array {
  const { data } = canvas.getContext('2d')!.getImageData(0, 0, canvas.width, canvas.height)
  const out = new Uint8Array(canvas.width * canvas.height)
  for (let i = 0, k = 0; i < out.length; i++, k += 4) out[i] = (data[k] * 77 + data[k + 1] * 151 + data[k + 2] * 28) >> 8
  return out
}

function whiteCanvas(w: number, h: number) {
  const canvas = document.createElement('canvas')
  canvas.width = Math.max(1, Math.round(w))
  canvas.height = Math.max(1, Math.round(h))
  const ctx = canvas.getContext('2d', { willReadFrequently: true })!
  ctx.fillStyle = '#fff'
  ctx.fillRect(0, 0, canvas.width, canvas.height)
  return { canvas, ctx }
}

const longest = 2400

/** A photo or picture, upright */
export async function readPicture(file: Blob): Promise<Picture> {
  let image: ImageBitmap
  try {
    image = await createImageBitmap(file, { imageOrientation: 'from-image' })
  } catch {
    throw new Error(tr('This picture can’t be read.', 'تعذّرت قراءة هذه الصورة.'))
  }
  const ratio = Math.min(1, longest / Math.max(image.width, image.height))
  const { canvas, ctx } = whiteCanvas(image.width * ratio, image.height * ratio)
  ctx.imageSmoothingQuality = 'high'
  ctx.drawImage(image, 0, 0, canvas.width, canvas.height)
  image.close()
  return { canvas, grey: greyOf(canvas), unitsPerPixel: 1 }
}

/** A page of a PDF as a picture */
export async function renderPage(pdf: PDFDocument, number: number): Promise<Picture> {
  const page = await pdf.getPage(number)
  const size = page.getViewport({ scale: 1 })
  const scale = Math.min(longest / Math.max(size.width, size.height), 6)
  const viewport = page.getViewport({ scale })
  const { canvas } = whiteCanvas(viewport.width, viewport.height)
  await page.render({ canvas, viewport, background: '#fff' }).promise
  return { canvas, grey: greyOf(canvas), unitsPerPixel: 1 / scale }
}

export interface LineOptions { threshold: number | null; minLength: number; straighten: boolean }

/** The lines of a picture, found by the core */
export function findLines(p: Picture, o: LineOptions, name: string, scan: boolean): Opened {
  const { width, height } = p.canvas
  const payload = new Uint8Array(20 + p.grey.length), head = new DataView(payload.buffer)
  ;[width, height, o.threshold ?? -1, Math.round(o.minLength), o.straighten ? 1 : 0].forEach((v, i) => head.setInt32(i * 4, v, true))
  payload.set(p.grey, 20)
  const found = callWithBytes<Answer>(`drawing.lines:${name}`, payload).drawing
  if (!scan) return found
  // A PDF page: in its own points
  const k = p.unitsPerPixel, d = found.drawing
  return call<Answer>('drawing.open', {
    drawing: {
      ...d, source: 'scan', underlayRect: d.underlayRect?.map((v) => v * k),
      entities: d.entities.map((e) => ({ ...e, points: e.points.map((v) => v * k) })),
    } satisfies Drawing,
  }).drawing
}
