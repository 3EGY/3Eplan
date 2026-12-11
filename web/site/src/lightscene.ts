// The project lit by its lamps and the daylight: the core works out the light on every point of the model, three.js shows it
import * as THREE from 'three'
import type { Plan, Vec3 } from './model'
import { maxHeight, planBounds } from './model'
import { disposeAll, parse, Stage, toScene } from './stage3d'

export interface LampLook { id: string; level: number; color: string; lumens: number; beam: number; shape: string }
export interface Beam { id: string; at: Vec3; axis: Vec3 }
export interface SwitchDot { id: string; at: Vec3; on: boolean }

/** A part of the model and where its points are in the core's list */
interface Piece { mesh: THREE.Mesh; first: number; count: number; colors: THREE.BufferAttribute; look: THREE.MeshBasicMaterial; type: string; layer: string }

/** The core gives lux; this many are 1 on screen, before the exposure */
const unit = 1000

const ramp: [number, THREE.Color][] = ([[0, '#050514'], [25, '#1b1466'], [75, '#0b5fd0'], [150, '#00b3a4'], [300, '#3fc94a'], [500, '#f2e018'], [750, '#f58a1f'], [1200, '#e01e1e'], [2500, '#ffffff']] as [number, string][])
  .map(([lux, c]) => [lux, new THREE.Color(c)])

/** The colours of the lux map, for its legend */
export const luxSteps: [number, string][] = ramp.slice(0, -1).map(([lux, c]) => [lux, '#' + c.getHexString()])

/** Floors as they look: a picture repeated over the floor, and how many metres it covers */
const textures = new Map<string, { map: THREE.Texture; metres: number }>()
function floorTexture(finish: string | undefined) {
  if (!finish || !['fin.parquet', 'fin.floortile', 'fin.marble'].includes(finish)) return null
  const known = textures.get(finish)
  if (known) return known
  const size = 512
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = size
  const c = canvas.getContext('2d')!
  let seed = 7
  const random = () => ((seed = (seed * 16807) % 2147483647) / 2147483647)
  let metres = 1.2
  if (finish === 'fin.parquet') {
    metres = 1.6
    const rows = 8, h = size / rows
    for (let r = 0; r < rows; r++) {
      for (let x = r % 2 ? -size / 2 : 0; x < size; x += size / (r % 3 ? 1 : 2)) {
        const w = size / (r % 3 ? 1 : 2), v = random() * 26 - 13
        c.fillStyle = `rgb(${172 + v},${124 + v},${82 + v})`
        c.fillRect(x, r * h, w, h)
        for (let k = 0; k < 9; k++) {
          c.fillStyle = `rgba(70,40,15,${0.05 + random() * 0.07})`
          c.fillRect(x, r * h + random() * h, w, 1 + random() * 2)
        }
        c.fillStyle = 'rgba(50,28,10,.55)'
        c.fillRect(x, r * h, 2, h)
      }
      c.fillStyle = 'rgba(50,28,10,.55)'
      c.fillRect(0, r * h, size, 2)
    }
  } else {
    const marble = finish === 'fin.marble'
    const n = 2
    for (let i = 0; i < n; i++) {
      for (let j = 0; j < n; j++) {
        const s = size / n, v = random() * 8 - 4
        c.fillStyle = marble ? `rgb(${234 + v},${231 + v},${225 + v})` : `rgb(${208 + v},${204 + v},${196 + v})`
        c.fillRect(i * s, j * s, s, s)
        if (!marble) continue
        c.save()
        c.beginPath()
        c.rect(i * s, j * s, s, s)
        c.clip()
        for (let k = 0; k < 7; k++) {
          c.strokeStyle = `rgba(120,118,125,${0.08 + random() * 0.16})`
          c.lineWidth = 0.7 + random() * 2
          let x = i * s + random() * s, y = j * s + random() * s
          c.beginPath()
          c.moveTo(x, y)
          for (let q = 0; q < 8; q++) c.lineTo((x += (random() - 0.35) * 60), (y += (random() - 0.45) * 50))
          c.stroke()
        }
        c.restore()
      }
    }
    c.strokeStyle = marble ? 'rgba(150,146,140,.6)' : 'rgba(120,116,110,.8)'
    c.lineWidth = marble ? 2 : 3
    for (let i = 0; i <= n; i++) {
      c.strokeRect((i * size) / n, -5, 0.01, size + 10)
      c.strokeRect(-5, (i * size) / n, size + 10, 0.01)
    }
  }
  const map = new THREE.CanvasTexture(canvas)
  map.colorSpace = THREE.SRGBColorSpace
  map.wrapS = map.wrapT = THREE.RepeatWrapping
  map.anisotropy = 8
  const out = { map, metres }
  textures.set(finish, out)
  return out
}

let haloPicture: THREE.Texture | null = null
function haloTexture() {
  if (haloPicture) return haloPicture
  const canvas = document.createElement('canvas')
  canvas.width = canvas.height = 128
  const c = canvas.getContext('2d')!
  const g = c.createRadialGradient(64, 64, 0, 64, 64, 64)
  g.addColorStop(0, 'rgba(255,255,255,.95)')
  g.addColorStop(0.12, 'rgba(255,255,255,.5)')
  g.addColorStop(0.4, 'rgba(255,255,255,.12)')
  g.addColorStop(1, 'rgba(255,255,255,0)')
  c.fillStyle = g
  c.fillRect(0, 0, 128, 128)
  haloPicture = new THREE.CanvasTexture(canvas)
  haloPicture.colorSpace = THREE.SRGBColorSpace
  return haloPicture
}

/** A glow that faces the eye. It is taken as nearer than it is, or the ceiling it hangs from would cut it in half */
function glow(color: THREE.ColorRepresentation, opacity: number, add: boolean) {
  const m = new THREE.SpriteMaterial({ map: haloTexture(), color, blending: add ? THREE.AdditiveBlending : THREE.NormalBlending, depthWrite: false, transparent: true, opacity, toneMapped: false })
  m.onBeforeCompile = (shader) => {
    shader.vertexShader = shader.vertexShader.replace('#include <fog_vertex>', `#include <fog_vertex>
      vec4 nearer = projectionMatrix * vec4( mvPosition.xy, min( mvPosition.z + 0.3, -0.03 ), 1.0 );
      gl_Position.z = nearer.z / nearer.w * gl_Position.w;`)
  }
  return new THREE.Sprite(m)
}

export class LightStage extends Stage {
  /** The core's light at every point, lux */
  private lux: Float32Array | null = null
  private pieces: Piece[] = []
  private model: THREE.Group | null = null
  private marks = new THREE.Group()
  private chosen: THREE.Box3Helper | null = null
  private map = false
  private flats = new Map<boolean, THREE.MeshBasicMaterial>()
  private ceilings = false
  private auto = 1
  private gain = 1
  /** The lamps that are on: their fittings shine */
  private lit = new Map<string, THREE.Color>()
  /** Standing in a room */
  inside = false

  constructor(private view: HTMLCanvasElement) {
    super(view)
    for (const o of [...this.scene.children]) if ((o as THREE.Light).isLight) this.scene.remove(o)
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping
    this.scene.background = new THREE.Color('#05060a')
    this.scene.add(this.marks)
    view.addEventListener('wheel', this.wheel, { passive: false })
  }

  // MARK: - The model

  async load(glb: Uint8Array, finishes: Map<string, string | undefined>, plan: Plan) {
    const g = await parse(glb)
    const pieces: Piece[] = []
    const looks = new Map<string, THREE.MeshBasicMaterial>()
    g.updateMatrixWorld(true)
    g.traverse((node) => {
      const mesh = node as THREE.Mesh
      if (!mesh.isMesh) return
      const d = mesh.userData as Record<string, string>
      const old = mesh.material as THREE.MeshStandardMaterial
      const position = mesh.geometry.getAttribute('position')
      const texture = d.type === 'floor' ? floorTexture(finishes.get(d.id)) : null
      const key = [old.name, old.color.getHexString(), old.opacity, texture ? d.id : '', d.type === 'ceiling'].join('|')
      let look = looks.get(key)
      if (!look) {
        const solid = d.type === 'ceiling' || old.opacity > 0.99
        look = new THREE.MeshBasicMaterial({ vertexColors: true, side: THREE.DoubleSide, transparent: !solid, opacity: solid ? 1 : old.opacity, depthWrite: solid })
        // The model's colours are written as screen colours
        if (texture) look.map = texture.map
        else look.color.setRGB(old.color.r, old.color.g, old.color.b, THREE.SRGBColorSpace)
        // Glass gives little light back: it is what is behind it that shows
        if (!solid) look.color.multiplyScalar(0.3)
        looks.set(key, look)
      }
      if (texture) {
        const uv = new Float32Array(position.count * 2)
        for (let i = 0; i < position.count; i++) {
          uv[i * 2] = position.getX(i) / texture.metres
          uv[i * 2 + 1] = -position.getZ(i) / texture.metres
        }
        mesh.geometry.setAttribute('uv', new THREE.BufferAttribute(uv, 2))
      }
      old.dispose()
      const colors = new THREE.BufferAttribute(new Float32Array(position.count * 3), 3)
      colors.setUsage(THREE.DynamicDrawUsage)
      mesh.geometry.setAttribute('color', colors)
      mesh.material = look
      pieces.push({ mesh, first: Number(d.v0 ?? 0), count: position.count, colors, look, type: d.type ?? '', layer: d.layer ?? '' })
    })
    const first = !this.model
    if (this.model) {
      this.scene.remove(this.model)
      this.drop(this.model)
    }
    this.model = g
    this.pieces = pieces
    this.scene.add(g)
    this.hideLayers(this.hidden)
    this.showMap(this.map)
    if (first) this.overview(plan)
  }

  /** Frees a model, keeping the shared floor pictures */
  private drop(g: THREE.Group) {
    for (const p of this.pieces) {
      p.mesh.geometry.dispose()
      p.look.dispose()
    }
    g.clear()
  }

  // MARK: - Light

  setLight(lux: Float32Array) {
    this.lux = lux
    this.paint()
  }

  private paint() {
    const lux = this.lux
    if (!lux) return
    let sum = 0, n = 0
    for (const p of this.pieces) {
      const out = p.colors.array as Float32Array, from = p.first * 3
      if (from + out.length > lux.length) continue
      if (this.map) {
        for (let i = 0; i < out.length; i += 3) {
          const y = 0.2126 * lux[from + i] + 0.7152 * lux[from + i + 1] + 0.0722 * lux[from + i + 2]
          let k = 1
          while (k < ramp.length - 1 && ramp[k][0] < y) k++
          const [a, ca] = ramp[k - 1], [b, cb] = ramp[k]
          const t = Math.min(1, Math.max(0, (y - a) / (b - a)))
          out[i] = ca.r + (cb.r - ca.r) * t
          out[i + 1] = ca.g + (cb.g - ca.g) * t
          out[i + 2] = ca.b + (cb.b - ca.b) * t
        }
      } else {
        for (let i = 0; i < out.length; i++) out[i] = lux[from + i] / unit
      }
      const glow = this.map ? undefined : this.lit.get(p.mesh.userData.id)
      if (glow) for (let i = 0; i < out.length; i += 3) {
        out[i] += glow.r
        out[i + 1] += glow.g
        out[i + 2] += glow.b
      }
      p.colors.needsUpdate = true
      if (p.type === 'wall' || p.type === 'floor') {
        for (let i = 0; i < out.length; i += 93) {
          const y = 0.2126 * lux[from + i] + 0.7152 * lux[from + i + 1] + 0.0722 * lux[from + i + 2]
          const k = Math.min(y, 2500)
          sum += k * k
          n += k
        }
      }
    }
    // The eye opens in the dark, but not all the way: a dim place looks dim, and an unlit one dark
    const usual = n ? sum / n : 100
    this.auto = (0.6 * unit) / (150 * Math.pow(Math.max(30, usual) / 150, 0.75))
    this.expose()
  }

  setGain(gain: number) {
    this.gain = gain
    this.expose()
  }

  private expose() {
    this.renderer.toneMappingExposure = this.map ? 1 : this.auto * this.gain
    this.draw()
  }

  setSky(color: string) {
    ;(this.scene.background as THREE.Color).set(this.map ? '#0b0d14' : color)
    this.draw()
  }

  showMap(on: boolean) {
    this.map = on
    this.renderer.toneMapping = on ? THREE.NoToneMapping : THREE.ACESFilmicToneMapping
    for (const p of this.pieces) {
      const m = p.mesh.material as THREE.MeshBasicMaterial
      if (on) {
        p.mesh.material = m === p.look ? this.flat(p.look) : m
      } else if (m !== p.look) {
        p.mesh.material = p.look
      }
    }
    this.marks.visible = !on
    this.paint()
  }

  private flat(look: THREE.MeshBasicMaterial) {
    let m = this.flats.get(look.transparent)
    if (!m) {
      m = new THREE.MeshBasicMaterial({ vertexColors: true, side: THREE.DoubleSide, transparent: look.transparent, opacity: look.transparent ? 0.3 : 1, depthWrite: !look.transparent, toneMapped: false })
      this.flats.set(look.transparent, m)
    }
    return m
  }

  showCeilings(on: boolean) {
    this.ceilings = on
    for (const p of this.pieces) if (p.type === 'ceiling') p.mesh.visible = (on || this.inside) && !this.hidden.has(p.layer)
    this.draw()
  }

  /** Layers left out of the view, by their CAD ids */
  private hidden = new Set<string>()
  hideLayers(hidden: Set<string>) {
    this.hidden = hidden
    for (const p of this.pieces) if (p.type !== 'ceiling') p.mesh.visible = !hidden.has(p.layer)
    this.showCeilings(this.ceilings)
  }

  // MARK: - Lamps

  /** The glow around lamps that are on, their beams, and a dot on each switch: one finds it in the dark */
  setLamps(lamps: LampLook[], beams: Beam[], switches: SwitchDot[], show: { halo: boolean; cones: boolean }) {
    for (const o of [...this.marks.children]) {
      this.marks.remove(o)
      const m = o as THREE.Mesh
      if (!(o as THREE.Sprite).isSprite) m.geometry?.dispose()
      ;(m.material as THREE.Material).dispose()
    }
    const before = [...this.lit].map(([id, c]) => id + c.getHexString()).join()
    this.lit = new Map(lamps.filter((l) => l.level > 0).map((l) => [l.id, new THREE.Color(l.color).multiplyScalar(0.15 + 0.6 * l.level)]))
    if (before !== [...this.lit].map(([id, c]) => id + c.getHexString()).join()) this.paint()
    const at = new Map(beams.map((b) => [b.id, b]))
    for (const l of lamps) {
      const b = at.get(l.id)
      if (!b || l.level <= 0) continue
      const power = Math.min(1.6, Math.sqrt((l.lumens * l.level) / 900))
      if (show.halo) {
        const s = glow(l.color, 0.55, true)
        s.position.copy(toScene(b.at)).addScaledVector(toScene(b.axis), 0.03)
        s.scale.setScalar(0.35 + 0.5 * power)
        s.raycast = () => {}
        this.marks.add(s)
      }
      if (show.cones && l.beam < 150 && l.shape !== 'round') {
        const ways = l.shape === 'upDown' ? [1, -1] : [1]
        for (const way of ways) this.marks.add(this.cone(b, l, way))
      }
    }
    for (const w of switches) {
      const s = glow(w.on ? '#30e070' : '#ff8a1f', 0.95, false)
      s.position.copy(toScene(w.at))
      s.scale.setScalar(0.13)
      s.userData = { type: 'trade element', id: w.id }
      this.marks.add(s)
    }
    this.draw()
  }

  private cone(b: Beam, l: LampLook, way: number): THREE.Mesh {
    const axis = toScene(b.axis).normalize().multiplyScalar(way), from = toScene(b.at)
    // Down to the floor, or three metres
    const h = axis.y < -0.2 ? Math.min(4, from.y / -axis.y) : 1.2
    const radius = Math.tan(((Math.min(l.beam, 130) / 2) * Math.PI) / 180) * h
    const g = new THREE.ConeGeometry(radius, h, 40, 10, true)
    const p = g.getAttribute('position'), colors = new Float32Array(p.count * 3)
    const c = new THREE.Color(l.color)
    for (let i = 0; i < p.count; i++) {
      const t = (p.getY(i) + h / 2) / h
      const k = t * t * 0.34 * Math.max(0.25, l.level)
      colors.set([c.r * k, c.g * k, c.b * k], i * 3)
    }
    g.setAttribute('color', new THREE.BufferAttribute(colors, 3))
    const m = new THREE.Mesh(g, new THREE.MeshBasicMaterial({ vertexColors: true, blending: THREE.AdditiveBlending, transparent: true, depthWrite: false, side: THREE.DoubleSide, toneMapped: false }))
    m.quaternion.setFromUnitVectors(new THREE.Vector3(0, -1, 0), axis)
    m.position.copy(from).addScaledVector(axis, h / 2)
    m.raycast = () => {}
    return m
  }

  /** Marks the element in hand */
  choose(id: string | null) {
    if (this.chosen) {
      this.scene.remove(this.chosen)
      this.chosen.geometry.dispose()
      this.chosen = null
    }
    const box = new THREE.Box3()
    if (id) for (const p of this.pieces) if (p.mesh.userData.id === id) box.expandByObject(p.mesh)
    if (!box.isEmpty()) {
      this.chosen = new THREE.Box3Helper(box.expandByScalar(0.04), new THREE.Color('#ff9f0a'))
      ;(this.chosen.material as THREE.Material).toneMapped = false
      this.chosen.raycast = () => {}
      this.scene.add(this.chosen)
    }
    this.draw()
  }

  // MARK: - Where one looks from

  overview(plan: Plan) {
    this.leave()
    const b = planBounds(plan), h = Math.max(2, maxHeight(plan))
    this.frameBox(new THREE.Vector3(b.min.x, 0, -b.max.y), new THREE.Vector3(b.max.x, h, -b.min.y))
  }

  /** Stands at a spot of the plan, at eye height */
  stand(at: { x: number; y: number }, look?: { x: number; y: number }) {
    this.framed = null
    const dir = new THREE.Vector3()
    if (look) dir.copy(toScene({ ...look, z: 1.45 })).sub(toScene({ ...at, z: 1.6 })).normalize()
    else this.camera.getWorldDirection(dir)
    const c = this.controls
    this.inside = true
    c.enablePan = c.enableZoom = false
    c.rotateSpeed = -0.2
    c.minDistance = c.maxDistance = 0.05
    c.enableDamping = false
    this.camera.fov = 68
    this.camera.near = 0.02
    this.camera.position.copy(toScene({ ...at, z: 1.6 }))
    c.target.copy(this.camera.position).addScaledVector(dir, 0.05)
    this.camera.updateProjectionMatrix()
    c.update()
    this.showCeilings(this.ceilings)
  }

  leave() {
    if (!this.inside) return
    const c = this.controls
    this.inside = false
    c.enablePan = c.enableZoom = true
    c.rotateSpeed = 1
    c.minDistance = 0
    c.maxDistance = Infinity
    c.enableDamping = true
    this.camera.fov = 45
    this.camera.near = 0.05
    this.camera.updateProjectionMatrix()
    this.showCeilings(this.ceilings)
  }

  private wheel = (e: WheelEvent) => {
    if (!this.inside) return
    e.preventDefault()
    this.camera.fov = Math.min(95, Math.max(28, this.camera.fov + Math.sign(e.deltaY) * 4))
    this.camera.updateProjectionMatrix()
    this.draw()
  }

  dispose() {
    this.view.removeEventListener('wheel', this.wheel)
    for (const p of this.pieces) p.look.map = null
    for (const m of this.flats.values()) m.dispose()
    disposeAll(this.marks)
    haloPicture = null
    super.dispose()
  }
}
