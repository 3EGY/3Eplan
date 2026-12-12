// The latest project on the home page, lit: every lamp on, at noon with the daylight turned down to 5%. The core works
// the light out once (the model is shown while it does), the browser keeps it until the project changes, and the model
// turns slowly
import * as THREE from 'three'
import { call, callBytes } from './core'
import { loadLights } from './ies'
import { whiteOf } from './lamps'
import type { Beam, LampLook } from './lightscene'
import { LightStage } from './lightscene'
import type { Circuits } from './links'
import type { Project } from './model'
import { maxHeight, planBounds } from './model'
import * as store from './store'

/** Noon, every button on and every lamp lit whether its runs are laid or not, daylight at 5% */
export const homeLight = { off: [] as string[], levels: {}, hour: 12, daylight: 0.05, needsRuns: false }

export interface LitModel {
  id: string; at: string
  glb: Uint8Array
  /** Red, green and blue lux at each point of the model; null: the model as it is, unlit */
  lux: Float32Array | null
  sky: string
  lamps: LampLook[]
  beams: Beam[]
  done: boolean
}

/** Goes up when what is kept changes */
const version = 1
const keyOf = (id: string) => `lit/${id}`

/** Fewer points than the lighting view: the picture is small */
const points = () => (matchMedia('(pointer: coarse)').matches || (navigator.hardwareConcurrency ?? 8) < 6 ? 24_000 : 40_000)

/** The light worked out before, while the project has not changed since */
export async function kept(p: Project): Promise<LitModel | null> {
  const saved = await store.getValue<LitModel & { v: number }>(keyOf(p.id))
  return saved?.v === version && saved.at === p.updatedAt && saved.lux ? saved : null
}

/** The project's model with no light worked out, when that fails */
export function unlit(p: Project): LitModel {
  call('project.open', { project: p })
  return { id: p.id, at: p.updatedAt, glb: callBytes('export.glb:view'), lux: null, sky: '', lamps: [], beams: [], done: true }
}

/**
 * Works the light out in small pieces, handing what there is to `show` every so often. Stops (giving null) once
 * `stop` says the core is wanted for something else: another project is opened.
 */
export async function bake(p: Project, show: (m: LitModel) => void, stop: () => boolean): Promise<LitModel | null> {
  await loadLights(p.id)
  if (stop()) return null
  call('project.open', { project: p })
  call('lighting.start', { state: homeLight, points: points() })
  const glb = callBytes('lighting.glb')
  const circuits = call<Circuits>('lighting.circuits', { state: homeLight })
  const lamps: LampLook[] = circuits.lamps.map((l) => ({
    id: l.id, level: l.level * l.spec.level, color: l.spec.color ?? whiteOf(l.spec.kelvin), lumens: l.spec.lumens, beam: l.spec.beam, shape: l.spec.shape,
  }))
  const beams = call<Beam[]>('lighting.beams')
  const sky = call<{ background: string }>('lighting.day', { state: homeLight }).background
  const now = (done: boolean): LitModel => {
    const b = callBytes('lighting.colors', { state: homeLight })
    return { id: p.id, at: p.updatedAt, glb, lux: new Float32Array(b.buffer, b.byteOffset, b.byteLength / 4), sky, lamps, beams, done }
  }
  let progress = 0, shown = 0
  while (progress < 1) {
    await new Promise((r) => setTimeout(r, 4))
    if (stop()) return null
    progress = call<{ progress: number }>('lighting.step', { ms: 28 }).progress
    if (progress < 1 && performance.now() - shown > 900) {
      show(now(false))
      shown = performance.now()
    }
  }
  const m = now(true)
  show(m)
  await store.putValue(keyOf(p.id), { ...m, v: version })
  return m
}

/** The lit model turning slowly; a sideways drag turns it too, up and down still scrolls the page */
export class LitTurntable {
  private stage: LightStage
  private glb: Uint8Array | null = null
  private queue: Promise<void> = Promise.resolve()
  private frame = 0
  private last = 0
  private onScreen = true
  private sight: IntersectionObserver
  private gone = false

  private sizes: ResizeObserver

  constructor(private canvas: HTMLCanvasElement, private p: Project) {
    const s = (this.stage = new LightStage(canvas))
    // This view draws every frame itself
    s.controls.removeEventListener('change', s.draw)
    const c = s.controls
    canvas.style.touchAction = 'pan-y'
    c.enableZoom = c.enablePan = false
    c.minPolarAngle = 0.5
    c.maxPolarAngle = 1.35
    c.autoRotate = !matchMedia('(prefers-reduced-motion: reduce)').matches
    c.autoRotateSpeed = 1.5
    this.sight = new IntersectionObserver((e) => {
      this.onScreen = e[e.length - 1].isIntersecting
      this.run()
    })
    this.sight.observe(canvas)
    // After the stage's own: it fits the drawing to the new size, this frames the model again
    this.sizes = new ResizeObserver(() => this.place())
    this.sizes.observe(canvas)
    document.addEventListener('visibilitychange', this.run)
  }

  /** Close enough to fill the picture as the model turns, from where the camera is now */
  private place() {
    if (!this.glb) return
    const s = this.stage, camera = s.camera, c = s.controls
    // The stage would frame the whole model again on each new size
    ;(s as unknown as { framed: unknown }).framed = null
    const b = planBounds(this.p.plan), height = Math.max(2, maxHeight(this.p.plan))
    const min = new THREE.Vector3(b.min.x, 0, -b.max.y), max = new THREE.Vector3(b.max.x, height, -b.min.y)
    const middle = min.clone().add(max).multiplyScalar(0.5), size = max.clone().sub(min)
    const reach = Math.max(Math.hypot(size.x, size.z) / 2, 1)
    const aspect = Math.max(1, this.canvas.clientWidth) / Math.max(1, this.canvas.clientHeight)
    camera.fov = 30
    const half = Math.tan((camera.fov * Math.PI) / 360), tilt = (38 * Math.PI) / 180
    const up = reach * Math.sin(tilt) + (size.y / 2) * Math.cos(tilt)
    const d = Math.max(up / half, reach / (half * aspect)) + reach * 0.35
    const from = camera.position.clone().sub(c.target)
    if (from.lengthSq() < 1e-9) from.set(0.62, 0.72, 0.86)
    c.target.copy(middle)
    camera.position.copy(middle).addScaledVector(from.normalize(), d)
    camera.far = Math.max(200, d * 6)
    camera.updateProjectionMatrix()
    c.update()
    s.renderer.render(s.scene, camera)
  }

  /** The light so far, or the finished one */
  show(m: LitModel): Promise<void> {
    this.queue = this.queue.then(async () => {
      if (this.gone || !m.lux) return
      if (m.glb !== this.glb) {
        this.glb = m.glb
        await this.stage.load(m.glb, new Map(this.p.design.finishes.map((f) => [f.roomId, f.floor])), this.p.plan)
        if (this.gone) return
        this.place()
      }
      this.stage.setLight(m.lux)
      this.stage.setSky(m.sky)
      this.stage.setLamps(m.lamps, m.beams, [], { halo: true, cones: false })
      this.run()
    }).catch((e) => console.warn('lit model', e))
    return this.queue
  }

  private step = (t: number) => {
    this.frame = requestAnimationFrame(this.step)
    this.stage.controls.update(this.last ? Math.min(0.1, (t - this.last) / 1000) : 0.016)
    this.last = t
    this.stage.renderer.render(this.stage.scene, this.stage.camera)
  }

  private run = () => {
    const go = this.onScreen && !document.hidden && !!this.glb && !this.gone
    if (go && !this.frame) {
      this.last = 0
      this.frame = requestAnimationFrame(this.step)
    } else if (!go && this.frame) {
      cancelAnimationFrame(this.frame)
      this.frame = 0
    }
  }

  stop() {
    this.gone = true
    this.run()
    this.sight.disconnect()
    this.sizes.disconnect()
    document.removeEventListener('visibilitychange', this.run)
    this.stage.dispose()
    this.stage.renderer.forceContextLoss()
  }
}
