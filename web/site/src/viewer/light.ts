// The project viewer's package (made by the core, ProjectViewer.swift) and its light: the model is lit here the way
// LightBaker.colors lights it, from the light each lamp and window gives each point for one lumen
import type { Beam } from '../lightscene'
import type { Vec2, Vec3 } from '../model'

export interface Layer { id: string; title: string; section: string; color: string }
export interface Room { id: string; name: string; area: number; height: number; floorPolygon: Vec2[] }
export interface Wall { id: string; start: Vec2; end: Vec2; height: number; outward: Vec2 }
export interface Lamp {
  id: string; code: string; title: string; room?: string; roomId?: string; at: Vec3; rgb: number[]; color: string
  lumens: number; watts: number; kelvin: number; maintenance: number; level: number; beam: number; shape: string
  problem?: string; switches: string[]; gang: number
}
export interface Switch {
  id: string; code: string; title: string; room?: string; at: Vec3; outward: Vec2; width: number; dimmer: boolean
  gangs: string[][]; partners: string[]; problem?: string
}
export interface Moment {
  id: string; title: string; hour: number; share: number; sunLux: number; skyLux: number; fillLux: number
  sunRGB: number[]; skyRGB: number[]; background: string; given?: number[]
}
export interface Meta {
  format: number; app: string; name: string; lang: 'ar' | 'en'; stamp: string; created: string; exported: string; bounds: number[]
  layers: Layer[]; rooms: Room[]; walls: Wall[]; finishes: Record<string, string>; lamps: Lamp[]; switches: Switch[]; beams: Beam[]
  moments: Moment[]; state: { off: string[]; levels: Record<string, number>; needsRuns: boolean; moment: string }
  points: number; meshLamps: string[]; sources: { lamp?: string; sky: number; count: number }[]
  chunks: Record<string, [number, number]>
}

export interface Pack {
  meta: Meta
  bytes(name: string): Uint8Array
  text(name: string): string
}

/** Reads the package written into the page: base 64, deflated */
export async function unpack(): Promise<Pack> {
  const text = document.getElementById('e3data')?.textContent?.trim() ?? ''
  const raw = atob(text)
  const packed = new Uint8Array(raw.length)
  for (let i = 0; i < raw.length; i++) packed[i] = raw.charCodeAt(i)
  const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream('deflate-raw'))
  const buffer = await new Response(stream).arrayBuffer()
  const decoder = new TextDecoder()
  if (decoder.decode(new Uint8Array(buffer, 0, 4)) !== 'E3V1') throw new Error('Not a 3Eplan viewer file')
  const length = new DataView(buffer).getUint32(4, true)
  const meta = JSON.parse(decoder.decode(new Uint8Array(buffer, 8, length))) as Meta
  const base = 8 + length
  const bytes = (name: string) => {
    const c = meta.chunks[name]
    return c ? new Uint8Array(buffer, base + c[0], c[1]) : new Uint8Array(0)
  }
  return { meta, bytes, text: (name) => decoder.decode(bytes(name)) }
}

const view = <T>(b: Uint8Array, make: new (buffer: ArrayBuffer, at: number, length: number) => T, size: number): T =>
  new make(b.buffer as ArrayBuffer, b.byteOffset, b.byteLength / size)

/** The light for one lumen comes as a step on a scale of powers of two */
const powers = (() => {
  const t = new Float32Array(65536)
  for (let q = 1; q < 65536; q++) t[q] = Math.pow(2, q / 2048 - 26)
  return t
})()

const clamp = (v: number, a: number, b: number) => Math.min(b, Math.max(a, v))

interface Source { lamp: number | null; sky: number; points: Uint32Array; cast: Float32Array }

export interface Now { off: Set<string>; levels: Record<string, number>; needsRuns: boolean }

export const keyOf = (id: string, gang: number) => `${id}/${gang}`

export class Light {
  readonly n: number
  private room: Int16Array
  private up: Int8Array
  private shade: Uint8Array
  private borrow: Int32Array
  private glowAt: Int32Array
  private sources: Source[] = []
  private suns = new Map<string, Uint8Array>()
  /** Each lamp's place in the model's list of shining parts */
  private shining: number[]
  private dimmers: Set<string>
  private out: Float32Array

  constructor(private meta: Meta, pack: Pack) {
    this.n = meta.points
    this.room = view(pack.bytes('room'), Int16Array, 2)
    this.up = view(pack.bytes('up'), Int8Array, 1)
    this.shade = pack.bytes('shade')
    this.borrow = view(pack.bytes('borrow'), Int32Array, 4)
    this.glowAt = view(pack.bytes('glow'), Int32Array, 4)
    const steps = view(pack.bytes('points'), Uint32Array, 4), steps16 = view(pack.bytes('cast'), Uint16Array, 2)
    const index = new Map(meta.lamps.map((l, i) => [l.id, i]))
    let at = 0
    for (const s of meta.sources) {
      const points = new Uint32Array(s.count), cast = new Float32Array(s.count)
      let p = 0
      for (let k = 0; k < s.count; k++) {
        p += steps[at + k]
        points[k] = p
        cast[k] = powers[steps16[at + k]]
      }
      at += s.count
      this.sources.push({ lamp: s.lamp ? index.get(s.lamp) ?? -1 : null, sky: s.sky, points, cast })
    }
    for (const m of meta.moments) {
      const sun = pack.bytes('sun.' + m.id)
      if (sun.length === this.n) this.suns.set(m.id, sun)
    }
    this.shining = meta.lamps.map((l) => meta.meshLamps.indexOf(l.id))
    this.dimmers = new Set(meta.switches.filter((w) => w.dimmer).map((w) => w.id))
    this.out = new Float32Array(this.n * 3)
  }

  /** How strongly each lamp shines, 0…1, as LightingState.level and the lamp's own dimming give it */
  levels(now: Now): number[] {
    return this.meta.lamps.map((l) => {
      const own = clamp(l.level, 0, 1)
      if (l.problem) {
        if (now.needsRuns) return 0
        if (!l.switches.length) return own
      }
      if (!l.switches.length) return now.needsRuns ? 0 : own
      let on = true, level = 1
      for (const id of l.switches) {
        const key = keyOf(id, l.gang)
        if (now.off.has(key)) on = !on
        const set = now.levels[key]
        if (this.dimmers.has(id) && set !== undefined) level *= clamp(set, 0, 1)
      }
      return on ? level * own : 0
    })
  }

  /** Red, green and blue lux at every point */
  colors(levels: number[], m: Moment): Float32Array {
    const o = this.out.fill(0), n = this.n, lamps = this.meta.lamps
    const glow = new Float32Array(this.meta.meshLamps.length * 3)
    for (const s of this.sources) {
      let r = 0, g = 0, b = 0
      if (s.lamp !== null) {
        if (s.lamp < 0) continue
        const level = levels[s.lamp]
        if (!(level > 0)) continue
        const l = lamps[s.lamp], power = l.lumens * level * clamp(l.maintenance, 0.1, 1)
        r = l.rgb[0] * power
        g = l.rgb[1] * power
        b = l.rgb[2] * power
        const k = this.shining[s.lamp]
        if (k >= 0) {
          const shine = 900 + 1600 * Math.min(power / 1500, 1)
          glow[k * 3] = l.rgb[0] * shine
          glow[k * 3 + 1] = l.rgb[1] * shine
          glow[k * 3 + 2] = l.rgb[2] * shine
        }
      } else {
        const power = m.skyLux * s.sky * 0.6
        if (power <= 0) continue
        r = m.skyRGB[0] * power
        g = m.skyRGB[1] * power
        b = m.skyRGB[2] * power
      }
      const points = s.points, cast = s.cast
      for (let k = 0; k < points.length; k++) {
        const v = points[k] * 3, e = cast[k]
        o[v] += e * r
        o[v + 1] += e * g
        o[v + 2] += e * b
      }
    }
    if (m.share > 0) {
      const sunCast = this.suns.get(m.id)
      const sun = sunCast ? m.sunLux : 0
      const fill = m.fillLux, sky = m.skyLux, given = m.given ?? []
      const [kr, kg, kb] = m.skyRGB, [sr, sg, sb] = m.sunRGB
      for (let v = 0; v < n; v++) {
        const room = this.room[v]
        if (room === -2) continue
        const up = this.up[v] / 127, shade = this.shade[v] / 255
        let soft = fill * (0.75 + 0.25 * up)
        if (room >= 0) soft *= shade
        else soft += sky * (0.3 + 0.3 * up)
        let straight = 0
        if (sun > 0 && sunCast) {
          straight = (sunCast[v] / 255) * sun
          if (room >= 0 && room < given.length) straight += given[room] * sun * shade
        }
        o[v * 3] += soft * kr + straight * sr
        o[v * 3 + 1] += soft * kg + straight * sg
        o[v * 3 + 2] += soft * kb + straight * sb
      }
    }
    const borrow = this.borrow
    for (let i = 0; i < borrow.length; i += 2) {
      const v = borrow[i] * 3, from = borrow[i + 1] * 3
      o[v] = o[from]
      o[v + 1] = o[from + 1]
      o[v + 2] = o[from + 2]
    }
    const at = this.glowAt
    for (let i = 0; i < at.length; i += 2) {
      const v = at[i] * 3, k = at[i + 1] * 3
      if (glow[k] + glow[k + 1] + glow[k + 2] > 0) {
        o[v] = glow[k]
        o[v + 1] = glow[k + 1]
        o[v + 2] = glow[k + 2]
      }
    }
    return o
  }
}
