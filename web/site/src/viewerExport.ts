// The project viewer file: the core works the light out in small pieces, then makes the package, which is deflated
// and written with the viewer script (public/viewer.js, see vite.viewer.config.ts) into one HTML page
import { call, callBytes } from './core'
import { tr } from './i18n'
import { loadLights } from './ies'
import type { Session } from './state'

/** Fewer points on a phone, as in the lighting view */
const points = () => (matchMedia('(pointer: coarse)').matches || (navigator.hardwareConcurrency ?? 8) < 6 ? 45_000 : 100_000)

async function deflate(bytes: Uint8Array): Promise<Uint8Array> {
  const stream = new Blob([bytes as BlobPart]).stream().pipeThrough(new CompressionStream('deflate-raw'))
  return new Uint8Array(await new Response(stream).arrayBuffer())
}

function base64(bytes: Uint8Array): string {
  let s = ''
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000))
  return btoa(s)
}

export async function viewerFile(s: Session, progress: (fraction: number) => void): Promise<Blob> {
  const reply = await fetch('./viewer.js')
  if (!reply.ok) throw new Error(tr('The viewer is missing from this site', 'ملف العارض غير موجود في هذا الموقع'))
  const script = await reply.text()
  await loadLights(s.project.id)
  // The switches as they were left in the lighting view
  let state: unknown
  try {
    state = JSON.parse(localStorage.getItem(`lighting/${s.project.id}`) ?? 'null') ?? undefined
  } catch {
    state = undefined
  }
  call('viewer.start', { state, points: points() })
  for (;;) {
    const p = call<{ progress: number }>('viewer.step', { ms: 60 }).progress
    progress(p)
    if (p >= 1) break
    await new Promise((r) => setTimeout(r, 0))
  }
  const packed = base64(await deflate(callBytes('viewer.package', { state })))
  const html = callBytes('viewer.page', { title: `${s.project.name} – 3Eplan`, script, packed })
  return new Blob([html as BlobPart], { type: 'text/html' })
}
