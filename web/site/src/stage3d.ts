// A 3D view that draws only when something changes, and what goes with it. Nothing here calls the core,
// so the project viewer file (src/viewer) uses it too
import * as THREE from 'three'
import { OrbitControls } from 'three/addons/controls/OrbitControls.js'
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js'
import type { Vec3 } from './model'

/** Plan (z up) to three.js (y up) and back */
export const toScene = (p: Vec3) => new THREE.Vector3(p.x, p.z, -p.y)
export const toPlan = (p: THREE.Vector3): Vec3 => ({ x: p.x, y: -p.z, z: p.y })

export const parse = (bytes: Uint8Array): Promise<THREE.Group> =>
  new GLTFLoader().parseAsync(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer, '').then((g) => g.scene)

export function light(scene: THREE.Scene) {
  scene.add(new THREE.HemisphereLight(0xffffff, 0xb9c2cf, 1.7))
  const sun = new THREE.DirectionalLight(0xffffff, 1.5)
  sun.position.set(4, 9, 6)
  scene.add(sun)
  const back = new THREE.DirectionalLight(0xffffff, 0.45)
  back.position.set(-6, 4, -5)
  scene.add(back)
}

export const background = new THREE.Color('#e8eff9')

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
