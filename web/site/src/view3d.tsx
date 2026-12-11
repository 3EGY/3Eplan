// The project in 3D: the core makes the model (GLB), three.js shows it
import { useEffect, useRef } from 'preact/hooks'
import * as THREE from 'three'
import { OrbitControls } from 'three/addons/controls/OrbitControls.js'
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js'
import { callBytes } from './core'
import { area, L, mm, openingTitle, tr } from './i18n'
import type { Plan, SitePhoto, Vec3 } from './model'
import { add, centroid, maxHeight, mul, norm, planBounds, planLayer, sub, wallDirection } from './model'
import { uiFont } from './shapes'
import type { Session } from './state'

export interface ModelOptions {
  /** Layers that are not shown (the core's layer ids) */
  hidden: string[]
  room?: string | null
  wall?: string
  /** The element in hand: its kind and id, as "stair:ST1" */
  selected?: string
  pending?: Vec3 | null
}

export interface ModelHit {
  kind: 'wall' | 'opening' | 'column' | 'stair' | 'item' | 'route' | 'object' | 'floor' | 'annotation' | 'photo' | 'other' | 'none'
  id?: string
  /** Where, in plan coordinates */
  point?: Vec3
}

/** Plan (z up) to three.js (y up) and back */
export const toScene = (p: Vec3) => new THREE.Vector3(p.x, p.z, -p.y)
export const toPlan = (p: THREE.Vector3): Vec3 => ({ x: p.x, y: -p.z, z: p.y })

export const parse = (bytes: Uint8Array): Promise<THREE.Group> =>
  new GLTFLoader().parseAsync(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer, '').then((g) => g.scene)

function light(scene: THREE.Scene) {
  scene.add(new THREE.HemisphereLight(0xffffff, 0xb9c2cf, 1.7))
  const sun = new THREE.DirectionalLight(0xffffff, 1.5)
  sun.position.set(4, 9, 6)
  scene.add(sun)
  const back = new THREE.DirectionalLight(0xffffff, 0.45)
  back.position.set(-6, 4, -5)
  scene.add(back)
}

const background = new THREE.Color('#e8eff9')

export interface LabelStyle { color: string; size: number }

/** A text that faces the camera and keeps its size on screen */
export function label(textValue: string, style: LabelStyle): THREE.Sprite {
  const scale = 3
  const canvas = document.createElement('canvas')
  const ctx = canvas.getContext('2d')!
  const font = `600 ${style.size * scale}px ${uiFont}`
  ctx.font = font
  const w = Math.ceil(ctx.measureText(textValue).width) + 12 * scale, h = Math.ceil(style.size * 1.5 * scale)
  canvas.width = w
  canvas.height = h
  ctx.font = font
  ctx.fillStyle = 'rgba(255,255,255,.86)'
  ctx.beginPath()
  ctx.roundRect(0, 0, w, h, 5 * scale)
  ctx.fill()
  ctx.fillStyle = style.color
  ctx.textAlign = 'center'
  ctx.textBaseline = 'middle'
  ctx.fillText(textValue, w / 2, h / 2)
  const texture = new THREE.CanvasTexture(canvas)
  texture.colorSpace = THREE.SRGBColorSpace
  const sprite = new THREE.Sprite(new THREE.SpriteMaterial({ map: texture, depthTest: false, sizeAttenuation: false, transparent: true }))
  sprite.userData = { label: true, w: w / scale, h: h / scale }
  sprite.renderOrder = 10
  return sprite
}

export function disposeAll(o: THREE.Object3D) {
  o.traverse((x) => {
    const m = x as THREE.Mesh
    m.geometry?.dispose?.()
    for (const mat of Array.isArray(m.material) ? m.material : m.material ? [m.material] : []) {
      ;(mat as THREE.SpriteMaterial).map?.dispose?.()
      mat.dispose()
    }
  })
}

/** A 3D view that draws only when something changes */
export class Stage {
  scene = new THREE.Scene()
  camera = new THREE.PerspectiveCamera(45, 1, 0.05, 500)
  renderer: THREE.WebGLRenderer
  controls: OrbitControls
  onTap?: (hits: THREE.Intersection[]) => void
  private frame = 0
  private observer: ResizeObserver
  private size = { w: 1, h: 1 }
  /** What was framed, until the person moves the view */
  protected framed: { min: THREE.Vector3; max: THREE.Vector3 } | null = null

  constructor(private canvas: HTMLCanvasElement) {
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, preserveDrawingBuffer: true })
    this.renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2))
    this.scene.background = background
    light(this.scene)
    this.controls = new OrbitControls(this.camera, canvas)
    this.controls.enableDamping = true
    this.controls.dampingFactor = 0.12
    this.controls.maxPolarAngle = Math.PI * 0.98
    this.controls.screenSpacePanning = true
    this.controls.addEventListener('change', this.draw)
    this.controls.addEventListener('start', () => { this.framed = null })
    this.observer = new ResizeObserver(() => {
      this.fit()
      if (this.framed) this.frameBox(this.framed.min, this.framed.max)
    })
    this.fit()
    this.observer.observe(canvas)
    let down: { x: number; y: number; t: number } | null = null
    canvas.addEventListener('pointerdown', (e) => { down = e.isPrimary ? { x: e.clientX, y: e.clientY, t: performance.now() } : null })
    canvas.addEventListener('pointerup', (e) => {
      if (!down || Math.hypot(e.clientX - down.x, e.clientY - down.y) > 7 || performance.now() - down.t > 700) return
      const r = canvas.getBoundingClientRect()
      const ray = new THREE.Raycaster()
      ray.setFromCamera(new THREE.Vector2(((e.clientX - r.left) / r.width) * 2 - 1, -((e.clientY - r.top) / r.height) * 2 + 1), this.camera)
      this.onTap?.(ray.intersectObjects(this.scene.children, true).filter((h) => {
        for (let o: THREE.Object3D | null = h.object; o; o = o.parent) if (!o.visible) return false
        return !h.object.userData.label
      }))
    })
  }

  draw = () => {
    if (this.frame) return
    this.frame = requestAnimationFrame(() => {
      this.frame = 0
      this.controls.update()
      this.renderer.render(this.scene, this.camera)
    })
  }

  private fit() {
    this.size = { w: Math.max(1, this.canvas.clientWidth), h: Math.max(1, this.canvas.clientHeight) }
    this.renderer.setSize(this.size.w, this.size.h, false)
    this.camera.aspect = this.size.w / this.size.h
    this.camera.updateProjectionMatrix()
    this.sizeLabels()
    this.draw()
  }

  /** Labels keep their size on the screen */
  sizeLabels() {
    const k = (2 * Math.tan((this.camera.fov * Math.PI) / 360)) / this.size.h
    this.scene.traverse((o) => { if (o.userData.label) o.scale.set(o.userData.w * k, o.userData.h * k, 1) })
  }

  /** Looks at a box from a corner above */
  frameBox(min: THREE.Vector3, max: THREE.Vector3) {
    this.framed = { min, max }
    const c = min.clone().add(max).multiplyScalar(0.5), r = Math.max(1, min.distanceTo(max) / 2)
    const d = (r / Math.sin((this.camera.fov * Math.PI) / 360)) * (this.camera.aspect < 1 ? 1.15 / Math.max(0.45, this.camera.aspect) : 1.02)
    this.controls.target.copy(c)
    this.camera.position.copy(c).add(new THREE.Vector3(0.5, 0.72, 0.72).normalize().multiplyScalar(d))
    this.camera.far = Math.max(200, d * 6)
    this.camera.updateProjectionMatrix()
    this.controls.update()
    this.draw()
  }

  picture(): string {
    this.renderer.render(this.scene, this.camera)
    return this.canvas.toDataURL('image/png')
  }

  dispose() {
    cancelAnimationFrame(this.frame)
    this.observer.disconnect()
    this.controls.dispose()
    disposeAll(this.scene)
    this.renderer.dispose()
  }
}

/** The model's part an object belongs to */
export function owner(o: THREE.Object3D | null): Record<string, string> | null {
  for (; o; o = o.parent) if (o.userData.type || o.userData.kind) return o.userData
  return null
}

/** What each part of the model is to the page */
const partKinds: Record<string, ModelHit['kind']> = {
  wall: 'wall', door: 'opening', window: 'opening', opening: 'opening', column: 'column', stairs: 'stair', 'trade element': 'item', route: 'route',
  'scanned object': 'object', floor: 'floor', ceiling: 'floor',
}

const unlit = (color: string | number, opacity = 1) => new THREE.MeshBasicMaterial({ color, transparent: opacity < 1, opacity })

function stickBetween(a: THREE.Vector3, b: THREE.Vector3, radius: number, color: string): THREE.Mesh {
  const d = b.clone().sub(a)
  const m = new THREE.Mesh(new THREE.CylinderGeometry(radius, radius, d.length(), 10), unlit(color))
  m.position.copy(a).add(b).multiplyScalar(0.5)
  m.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), d.normalize())
  return m
}

/** Labels, notes, measurements and photo positions */
function buildMarks(plan: Plan, o: ModelOptions): THREE.Group {
  const g = new THREE.Group()
  const shown = (id: string) => !o.hidden.includes(id)
  const dim = '#0a66c2', orange = '#d97700'
  const put = (t: string, at: Vec3, color: string, size: number) => {
    const s = label(t, { color, size })
    s.position.copy(toScene(at))
    g.add(s)
  }
  if (shown(planLayer.roomText)) {
    for (const r of plan.rooms) {
      if (r.floorPolygon.length < 3) continue
      const c = centroid(r.floorPolygon)
      put(L('%@ %@ m² · Height %@', r.name, area(r.area), mm(r.height)), { x: c.x, y: c.y, z: 0.15 }, '#1c1c1e', 13)
    }
  }
  if (shown(planLayer.dimension)) {
    for (const r of plan.rooms) {
      if (r.floorPolygon.length < 3 || (o.room && o.room !== r.id)) continue
      const c = centroid(r.floorPolygon)
      const corner = r.floorPolygon[0], p = add(corner, mul(norm(sub(c, corner)), 0.25))
      g.add(stickBetween(toScene({ ...p, z: 0 }), toScene({ ...p, z: r.height }), 0.008, dim))
      for (const z of [0, r.height]) {
        const tick = new THREE.Mesh(new THREE.BoxGeometry(0.12, 0.008, 0.12), unlit(dim))
        tick.position.copy(toScene({ ...p, z }))
        g.add(tick)
      }
      put(L('H %@', mm(r.height)), { ...p, z: r.height / 2 }, dim, 11)
    }
    for (const w of plan.walls) {
      const chosen = w.id === o.wall
      if (!chosen && o.room && !w.roomIds.includes(o.room)) continue
      let t = mm(w.length)
      if (w.measuredLength) t += L(' (measured %@)', mm(w.measuredLength))
      const roomHeight = Math.max(0, ...w.roomIds.map((id) => plan.rooms.find((r) => r.id === id)?.height ?? 0))
      if (roomHeight && Math.abs(w.height - roomHeight) > 0.03) t += L(' · H %@', mm(w.height))
      const m = mul(add(w.start, w.end), 0.5)
      put(t, { x: m.x, y: m.y, z: w.height + 0.15 }, chosen ? orange : dim, 12)
    }
    if (o.room) {
      for (const op of plan.openings) {
        const w = plan.walls.find((x) => x.id === op.wallId)
        if (!w?.roomIds.includes(o.room)) continue
        const p = sub(add(w.start, mul(wallDirection(w), op.centerOffset)), mul(w.outward, 0.15))
        const size = `${mm(op.width)}×${mm(op.height)}`
        const t = op.kind === 'window' ? L('%@ %@×%@ sill %@', openingTitle(op), mm(op.width), mm(op.height), mm(op.sillHeight)) : `${openingTitle(op)} ${size}`
        put(t, { ...p, z: op.sillHeight + op.height / 2 }, op.kind === 'door' ? '#1d7a43' : dim, 10)
      }
    }
  }
  const dot = (at: Vec3, radius: number, color: string, id?: string) => {
    const m = new THREE.Mesh(new THREE.SphereGeometry(radius, 16, 12), unlit(color))
    m.position.copy(toScene(at))
    if (id) m.userData = { kind: 'annotation', id }
    g.add(m)
  }
  for (const n of shown(planLayer.note) ? plan.annotations : []) {
    if (n.kind === 'note') {
      dot(n.position, 0.07, '#0a7aff', n.id)
      put(`${n.number}${n.photos.length ? ' 📷' : ''}`, { ...n.position, z: n.position.z + 0.16 }, '#0a7aff', 11)
    } else if (n.endPosition) {
      const a = toScene(n.position), b = toScene(n.endPosition)
      if (a.distanceTo(b) < 0.001) continue
      const line = stickBetween(a, b, 0.01, '#f08a00')
      line.userData = { kind: 'annotation', id: n.id }
      g.add(line)
      dot(n.position, 0.03, '#f08a00', n.id)
      dot(n.endPosition, 0.03, '#f08a00', n.id)
      const m = toPlan(a.clone().add(b).multiplyScalar(0.5))
      put('↔ ' + mm(n.distance ?? a.distanceTo(b)), { ...m, z: m.z + 0.1 }, orange, 11)
    }
  }
  if (o.pending) dot(o.pending, 0.04, '#f08a00')
  if (shown(planLayer.photo)) for (const p of plan.sitePhotos) if (!o.room || !p.roomId || p.roomId === o.room) g.add(photoMark(p))
  return g
}

function photoMark(p: SitePhoto): THREE.Group {
  const g = new THREE.Group()
  const at = toScene(p.cameraPosition), dir = toScene(p.cameraDirection).normalize()
  const box = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.1, 0.1), unlit('#8944ab'))
  box.position.copy(at)
  const cone = new THREE.Mesh(new THREE.ConeGeometry(0.07, 0.2, 16), unlit('#8944ab', 0.8))
  cone.position.copy(at).addScaledVector(dir, 0.2)
  cone.quaternion.setFromUnitVectors(new THREE.Vector3(0, -1, 0), dir)
  g.add(box, cone)
  g.userData = { kind: 'photo', id: p.id }
  return g
}

export function ModelView({ session, rev, options, onTap }: { session: Session; rev: number; options: ModelOptions; onTap: (h: ModelHit) => void }) {
  const canvas = useRef<HTMLCanvasElement>(null)
  const stage = useRef<Stage | null>(null)
  const model = useRef<THREE.Group | null>(null)
  const marks = useRef<THREE.Group | null>(null)
  const latest = useRef({ options, onTap, session })
  latest.current = { options, onTap, session }
  const framed = useRef(false)
  const job = useRef(0)

  const apply = () => {
    const g = model.current, st = stage.current
    if (!st) return
    const { options: o, session: s } = latest.current
    const plan = s.plan
    const roomName = o.room ? plan.rooms.find((r) => r.id === o.room)?.name : null
    const chosen = new THREE.Color('#f08a00')
    const hidden = new Set(o.hidden)
    g?.traverse((node) => {
      const d = node.userData as Record<string, string>
      if (!d.type) return
      let visible = !hidden.has(d.layer)
      if (d.type === 'ceiling') visible &&= !roomName || d.room === roomName
      else if (d.type === 'trade element' || d.type === 'route') visible &&= (!roomName || !d.room || d.room === roomName)
      node.visible = visible
      const mesh = node as THREE.Mesh
      if (!mesh.isMesh) return
      const kind = partKinds[d.type]
      const on = kind === 'floor'
        ? d.type === 'floor' && (d.id === o.room || o.selected === `room:${d.id}`)
        : d.id !== undefined && (kind === 'wall' ? d.id === o.wall : o.selected === `${kind}:${d.id}`)
      const mine = mesh.userData.plain as THREE.Material | undefined
      if (on && !mine) {
        mesh.userData.plain = mesh.material
        const m = (mesh.material as THREE.MeshStandardMaterial).clone()
        if (d.type === 'floor') m.color.set('#c7def5')
        else m.color.copy(chosen)
        mesh.material = m
      } else if (!on && mine) {
        ;(mesh.material as THREE.Material).dispose()
        mesh.material = mine
        delete mesh.userData.plain
      }
    })
    if (marks.current) {
      st.scene.remove(marks.current)
      disposeAll(marks.current)
    }
    marks.current = buildMarks(plan, o)
    st.scene.add(marks.current)
    st.sizeLabels()
    st.draw()
  }

  useEffect(() => {
    let st: Stage
    try {
      st = new Stage(canvas.current!)
    } catch (e) {
      console.warn(e)
      return
    }
    stage.current = st
    st.onTap = (hits) => {
      for (const h of hits) {
        const d = owner(h.object)
        const point = toPlan(h.point)
        // A ceiling is seen through, so a tap goes through it too
        if (!d || d.type === 'ceiling') continue
        const tap = latest.current.onTap
        if (d.kind) return tap({ kind: d.kind as ModelHit['kind'], id: d.id, point })
        return tap({ kind: partKinds[d.type] ?? 'other', id: d.id, point })
      }
      latest.current.onTap({ kind: 'none' })
    }
    return () => {
      stage.current = null
      st.dispose()
    }
  }, [])

  useEffect(() => {
    const mine = ++job.current
    const st = stage.current
    if (!st) return
    const t = setTimeout(() => {
      let bytes: Uint8Array
      try {
        bytes = callBytes('export.glb:view')
      } catch (e) {
        console.warn(e)
        return
      }
      void parse(bytes).then((g) => {
        if (mine !== job.current || stage.current !== st) return disposeAll(g)
        if (model.current) {
          st.scene.remove(model.current)
          disposeAll(model.current)
        }
        model.current = g
        // See-through parts are drawn after the solid ones
        g.traverse((n) => {
          const m = (n as THREE.Mesh).material as THREE.Material | undefined
          if (m?.transparent) m.depthWrite = false
        })
        st.scene.add(g)
        if (!framed.current) {
          framed.current = true
          const b = planBounds(latest.current.session.plan), h = Math.max(2, maxHeight(latest.current.session.plan))
          st.frameBox(new THREE.Vector3(b.min.x, 0, -b.max.y), new THREE.Vector3(b.max.x, h, -b.min.y))
        }
        apply()
      })
    }, framed.current ? 60 : 0)
    return () => clearTimeout(t)
  }, [rev, session])

  useEffect(apply, [JSON.stringify(options), rev])

  return <canvas ref={canvas} aria-label={tr('3D model', 'نموذج ثلاثي الأبعاد')} />
}

/** A small picture of the project open in the core, as in the project list */
export async function snapshot(width: number, height: number): Promise<string> {
  const g = await parse(callBytes('export.glb:view'))
  const canvas = document.createElement('canvas')
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, preserveDrawingBuffer: true })
  renderer.setSize(width, height, false)
  const scene = new THREE.Scene()
  scene.background = background
  light(scene)
  g.traverse((n) => { if (['ceiling', 'route'].includes(n.userData.type)) n.visible = false })
  scene.add(g)
  const box = new THREE.Box3().setFromObject(g), c = box.getCenter(new THREE.Vector3())
  const s = box.getSize(new THREE.Vector3()), reach = Math.hypot(s.x, s.z) / 2
  const half = Math.max(reach * 0.82 + s.y * 0.25, 1.5)
  const camera = new THREE.OrthographicCamera((-half * width) / height, (half * width) / height, half, -half, 0.05, 1000)
  const d = Math.max(reach, 2) * 4
  camera.position.set(c.x + d * 0.62, d * 0.72, c.z + d * 0.86)
  camera.lookAt(c)
  renderer.render(scene, camera)
  const url = canvas.toDataURL('image/jpeg', 0.85)
  disposeAll(g)
  renderer.dispose()
  renderer.forceContextLoss()
  return url
}

/** A model that turns slowly by itself, and by dragging; it rests while it is out of sight */
export async function turntable(canvas: HTMLCanvasElement, glb: Uint8Array): Promise<() => void> {
  const g = await parse(glb)
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true })
  renderer.setPixelRatio(Math.min(devicePixelRatio || 1, 2))
  const scene = new THREE.Scene()
  scene.background = background
  light(scene)
  g.traverse((n) => {
    if (['ceiling', 'route'].includes(n.userData.type)) n.visible = false
    const m = (n as THREE.Mesh).material as THREE.Material | undefined
    if (m?.transparent) m.depthWrite = false
  })
  scene.add(g)
  const box = new THREE.Box3().setFromObject(g), c = box.getCenter(new THREE.Vector3()), size = box.getSize(new THREE.Vector3())
  const reach = Math.max(Math.hypot(size.x, size.z) / 2, 1)
  const camera = new THREE.PerspectiveCamera(30, 1, 0.1, reach * 40 + 100)
  const controls = new OrbitControls(camera, canvas)
  // Sideways drags turn the model; up and down still scrolls the page
  canvas.style.touchAction = 'pan-y'
  controls.enableZoom = controls.enablePan = false
  controls.enableDamping = true
  controls.minPolarAngle = 0.5
  controls.maxPolarAngle = 1.35
  controls.autoRotate = !matchMedia('(prefers-reduced-motion: reduce)').matches
  controls.autoRotateSpeed = 1.5
  controls.target.copy(c)

  const place = () => {
    const w = Math.max(1, canvas.clientWidth), h = Math.max(1, canvas.clientHeight)
    renderer.setSize(w, h, false)
    camera.aspect = w / h
    camera.updateProjectionMatrix()
    const half = Math.tan((camera.fov * Math.PI) / 360), tilt = (38 * Math.PI) / 180
    const up = reach * Math.sin(tilt) + (size.y / 2) * Math.cos(tilt)
    const d = Math.max(up / half, reach / (half * camera.aspect)) + reach * 0.35
    const from = camera.position.clone().sub(c)
    if (from.lengthSq() < 1e-9) from.set(0.62, 0.72, 0.86)
    camera.position.copy(c).addScaledVector(from.normalize(), d)
    renderer.render(scene, camera)
  }
  camera.position.copy(c)
  place()

  let frame = 0, onScreen = true, last = 0
  const step = (t: number) => {
    frame = requestAnimationFrame(step)
    controls.update(last ? Math.min(0.1, (t - last) / 1000) : 0.016)
    last = t
    renderer.render(scene, camera)
  }
  const run = () => {
    const go = onScreen && !document.hidden
    if (go && !frame) {
      last = 0
      frame = requestAnimationFrame(step)
    } else if (!go && frame) {
      cancelAnimationFrame(frame)
      frame = 0
    }
  }
  const sizes = new ResizeObserver(place), sight = new IntersectionObserver((e) => {
    onScreen = e[e.length - 1].isIntersecting
    run()
  })
  sizes.observe(canvas)
  sight.observe(canvas)
  document.addEventListener('visibilitychange', run)
  run()
  return () => {
    cancelAnimationFrame(frame)
    sizes.disconnect()
    sight.disconnect()
    document.removeEventListener('visibilitychange', run)
    controls.dispose()
    disposeAll(g)
    renderer.dispose()
    renderer.forceContextLoss()
  }
}

/** The model as a USDZ file */
export async function usdz(glb = callBytes('export.glb')): Promise<Uint8Array> {
  const { USDZExporter } = await import('three/addons/exporters/USDZExporter.js')
  const g = await parse(glb)
  // USDZ has no two-sided surfaces and needs normals: each face is written once from either side
  g.traverse((n) => {
    const mesh = n as THREE.Mesh
    if (!mesh.isMesh) return
    const flat = mesh.geometry.index ? mesh.geometry.toNonIndexed() : mesh.geometry
    const from = flat.getAttribute('position').array, count = from.length
    const both = new Float32Array(count * 2)
    both.set(from)
    for (let i = 0; i + 8 < count; i += 9) {
      for (let k = 0; k < 3; k++) for (let x = 0; x < 3; x++) both[count + i + k * 3 + x] = from[i + (2 - k) * 3 + x]
    }
    mesh.geometry = new THREE.BufferGeometry().setAttribute('position', new THREE.BufferAttribute(both, 3))
    mesh.geometry.computeVertexNormals()
    for (const m of [mesh.material].flat()) m.side = THREE.FrontSide
  })
  const out = await new USDZExporter().parseAsync(g)
  disposeAll(g)
  return out as Uint8Array
}

/** Where pictures for AI tools are taken from: the manual photos, then some of the automatic ones; with none, a corner of each room */
function shotsOf(plan: Plan, most = 12) {
  const auto = plan.sitePhotos.filter((p) => p.isAuto)
  const picked = plan.sitePhotos.filter((p) => !p.isAuto).slice(0, most)
  const step = Math.max(auto.length / Math.max(1, most - picked.length), 1)
  for (let i = 0; Math.floor(i) < auto.length && picked.length < most; i += step) picked.push(auto[Math.floor(i)])
  if (picked.length) return picked.map((p) => ({ id: p.id, photo: p.path as string | undefined, position: p.cameraPosition, direction: p.cameraDirection, up: p.cameraUp, fov: p.verticalFov }))
  return plan.rooms.filter((r) => r.floorPolygon.length >= 3).map((r) => {
    const c = centroid(r.floorPolygon)
    const far = r.floorPolygon.reduce((a, b) => (Math.hypot(b.x - c.x, b.y - c.y) > Math.hypot(a.x - c.x, a.y - c.y) ? b : a))
    const eye = add(c, mul(sub(far, c), 0.85)), flat = norm(sub(c, eye))
    return { id: r.id, photo: undefined as string | undefined, position: { ...eye, z: 1.5 }, direction: { ...flat, z: -0.12 }, up: { x: 0, y: 0, z: 1 }, fov: 70 }
  })
}

/** For each place: the empty rooms as seen from there, and a depth map (near is white) */
export async function renderShots(plan: Plan): Promise<{ id: string; photo?: string; whitebox: Blob; depth: Blob }[]> {
  const shots = shotsOf(plan)
  if (!shots.length) return []
  const g = await parse(callBytes('export.glb:view'))
  g.traverse((n) => {
    if (['trade element', 'route'].includes(n.userData.type)) n.visible = false
    const m = (n as THREE.Mesh).material as THREE.Material | undefined
    if (m && n.userData.type === 'ceiling') { m.transparent = false; m.opacity = 1 }
  })
  const canvas = document.createElement('canvas')
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, preserveDrawingBuffer: true })
  renderer.setSize(1080, 1440, false)
  const scene = new THREE.Scene()
  light(scene)
  scene.add(g)
  const depthMaterial = new THREE.ShaderMaterial({
    side: THREE.DoubleSide,
    vertexShader: 'varying vec3 p; void main() { vec4 v = modelViewMatrix * vec4(position, 1.0); p = v.xyz; gl_Position = projectionMatrix * v; }',
    fragmentShader: 'varying vec3 p; void main() { float v = clamp(1.0 - (length(p) - 0.3) / 5.7, 0.0, 1.0); gl_FragColor = vec4(v, v, v, 1.0); }',
  })
  const picture = () => new Promise<Blob>((resolve, reject) => canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('picture'))), 'image/png'))
  const out: { id: string; photo?: string; whitebox: Blob; depth: Blob }[] = []
  for (const s of shots) {
    const camera = new THREE.PerspectiveCamera(s.fov, 1080 / 1440, 0.05, 200)
    camera.position.copy(toScene(s.position))
    camera.up.copy(toScene(s.up)).normalize()
    camera.lookAt(camera.position.clone().add(toScene(s.direction).normalize()))
    scene.background = new THREE.Color(0.82, 0.82, 0.82)
    scene.overrideMaterial = null
    renderer.render(scene, camera)
    const whitebox = await picture()
    scene.background = new THREE.Color(0, 0, 0)
    scene.overrideMaterial = depthMaterial
    renderer.render(scene, camera)
    out.push({ id: s.id, photo: s.photo, whitebox, depth: await picture() })
  }
  disposeAll(g)
  renderer.dispose()
  renderer.forceContextLoss()
  return out
}

/** A small turnable view of a model */
export function modelViewer(canvas: HTMLCanvasElement) {
  const stage = new Stage(canvas)
  let model: THREE.Group | null = null
  let alive = true, framed = false
  const viewer = {
    /** The name of the part that was tapped */
    onTap: undefined as ((name: string | null, info?: Record<string, string>) => void) | undefined,
    frame() {
      if (!model) return
      const box = new THREE.Box3().setFromObject(model)
      if (!box.isEmpty()) stage.frameBox(box.min, box.max)
    },
    show(glb: Uint8Array) {
      void parse(glb).then((g) => {
        if (!alive) return disposeAll(g)
        if (model) {
          stage.scene.remove(model)
          disposeAll(model)
        }
        model = g
        g.traverse((n) => {
          const m = (n as THREE.Mesh).material as THREE.Material | undefined
          if (m?.transparent) m.depthWrite = false
        })
        stage.scene.add(g)
        const box = new THREE.Box3().setFromObject(g)
        if (!box.isEmpty() && !framed) {
          framed = true
          const c = box.getCenter(new THREE.Vector3()), r = Math.max(0.03, box.getSize(new THREE.Vector3()).length() / 2)
          stage.controls.target.copy(c)
          stage.camera.near = r / 50
          stage.camera.far = Math.max(200, r * 20)
          stage.camera.position.copy(c).add(new THREE.Vector3(0.55, 0.45, 1).normalize().multiplyScalar(r * 3))
          stage.camera.updateProjectionMatrix()
        }
        stage.draw()
      })
    },
    dispose() {
      alive = false
      stage.dispose()
    },
  }
  stage.onTap = (hits) => {
    let name: string | null = null, info: Record<string, string> | undefined
    for (let o: THREE.Object3D | null = hits[0]?.object ?? null; o && o !== model; o = o.parent) {
      if (o.userData.collection) {
        info = o.userData as Record<string, string>
        name = String(info.name ?? o.name)
      }
    }
    viewer.onTap?.(name, info)
  }
  return viewer
}
