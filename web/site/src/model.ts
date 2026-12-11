// The project as the Swift core reads and writes it (ThreeEPlan/Core/Model)

export interface Vec2 { x: number; y: number }
export interface Vec3 { x: number; y: number; z: number }

export interface Room { id: string; name: string; category: string; floorPolygon: Vec2[]; height: number; area: number }
export interface Wall {
  id: string; roomIds: string[]; start: Vec2; end: Vec2; length: number; height: number; thickness: number
  outward: Vec2; measuredLength?: number; isCurved: boolean; thicknessLinked?: boolean; heightLinked?: boolean
}
export type OpeningKind = 'door' | 'window' | 'opening'
export interface Opening {
  id: string; kind: OpeningKind; wallId: string; centerOffset: number; width: number; height: number; sillHeight: number
  isOpen?: boolean; style?: string; hinge?: 'left' | 'right'; opensOutward?: boolean
  /** What closes the wall above and below it (missing: masonry) */
  above?: OpeningFill; below?: OpeningFill
  /** How solid the glass looks in 3D (missing: see-through) */
  opacity?: number
}
export type OpeningFill = 'wall' | 'glass' | 'open'
export const usualGlass = 0.35
/** `start` is the middle of the lowest edge and `yaw` the way up (radians); `base` below 0 leads down from this floor */
export interface Stair {
  id: string; start: Vec2; yaw: number; width: number; tread: number; steps: number; rise: number; base: number
  shape: 'straight' | 'lShape' | 'uShape' | 'threeFlights'; turnsRight: boolean; firstSteps?: number; middleSteps?: number; gap?: number; landing?: number
  /** Steps that wind around each corner in place of its landing */
  winders?: number
  /** More or fewer steps keep its length on the plan */
  keepLength?: boolean; source: string
  under?: 'slab' | 'solid' | 'treads'; waist?: number; nosing?: number; rail?: 'off' | 'right' | 'left' | 'both'; railHeight?: number; color?: number[]
}
/** A real layer of the project with what is on it */
export interface SurveyMember { kind: 'wall' | 'opening' | 'column' | 'stair' | 'room' | 'note' | 'photo' | 'item' | 'route' | 'object'; id: string; title: string; detail: string }
export interface SurveyLayer { id: string; title: string; section: string; color: string; count: number; members: SurveyMember[] }
export interface Column {
  id: string; kind: 'pilaster' | 'freestanding'; center: Vec2; width: number; depth: number; yaw: number; height: number
  wallIds: string[]; source: string
}
export interface Fixture { id: string; category: string; name: string; roomId?: string; center: Vec3; size: Vec3; yaw: number }
export interface Annotation {
  id: string; number: number; kind: 'note' | 'measurement'; text: string; position: Vec3; endPosition?: Vec3
  distance?: number; photos: string[]; createdAt: string; cameraPosition?: Vec3; cameraDirection?: Vec3
}
export interface SitePhoto {
  id: string; path: string; roomId?: string; wallId?: string; cameraPosition: Vec3; cameraDirection: Vec3; cameraUp: Vec3
  verticalFov: number; target?: Vec3; isAuto: boolean; createdAt: string
}
export interface Plan {
  schemaVersion: number
  meta: { projectName: string; createdAt: string; device: string; appVersion: string; units: string; coordinateSystem: string; notes: string[] }
  rooms: Room[]; walls: Wall[]; openings: Opening[]; fixtures: Fixture[]; annotations: Annotation[]
  sitePhotos: SitePhoto[]; columns: Column[]; stairs?: Stair[]; north?: unknown
}

export type Trade = 'electrical' | 'plumbing' | 'finishes' | 'carpentry' | 'furniture'
export type Status = 'existing' | 'proposed'
export interface Conductor { role: string; color: string; sizeMM2: number; cable: string }
/** How a lamp lights */
export interface LightSpec {
  watts: number; lumens: number; kelvin: number; beam: number; field: number; shape: 'down' | 'upDown' | 'round'; cri: number; level: number
  maintenance: number; tilt: number; turn: number; color?: string; ies?: string; switchId?: string; gang?: number; noSwitch?: boolean
}
export interface Item {
  id: string; code: string; typeId: string; status: Status; layer: string; position: Vec3; wallId?: string; roomId?: string
  notes: string; groupId?: string; rotation: number; size?: Vec3; autoAdjusted: boolean; source: string; light?: LightSpec
}
export interface Route {
  id: string; code: string; layer: string; startId: string; endId: string; waypoints: Vec2[]; elevation: number
  diameterMM: number; quantity: number; notes: string; kind: string; isAuto: boolean; underFloor: boolean; conductors: Conductor[]
}
export interface Finish { roomId: string; walls?: string; ceiling?: string; floor?: string; wallTileHeight?: number }
export interface Design {
  items: Item[]; routes: Route[]; finishes: Finish[]; counters: Record<string, number>; nextRoute: number
  maxRunMeters: number; maxBends: number
}
/** Lamps that give light, and the switches that work them */
export const isLamp = (typeId: string) => ['el.lceil', 'el.lspot', 'el.lchand', 'el.lpanel', 'el.lstrip', 'el.lwall', 'el.lout'].includes(typeId)
export const isLightSwitch = (typeId: string) => ['el.sw1', 'el.sw2', 'el.sw3', 'el.sw2way', 'el.swdim'].includes(typeId)
export interface Project { id: string; name: string; createdAt: string; updatedAt: string; plan: Plan; design: Design; spatial?: unknown }

export interface Settings {
  building: { wallThickness: number; wallHeight: number }
  electrical: {
    switchHeight: number; socketHeight: number; wallLightHeight: number; lowCurrentLowHeight: number; lowCurrentHighHeight: number
    splitACBelowCeiling: number; windowACHeight: number; doorOffset: number; doorRuleRange: number; doorRule: string
    socketNearSwitchRange: number; socketNearSwitch: string; socketShift: number; socketBelowHeight: number
    avoidOpenings: boolean; mergeDistance: number
  }
  plumbing: { pipeElevation: number; defaultPipeDiameter: number }
  finishes: { coats: number; coverage: number; wastePercent: number; deductOpenings: boolean; includeCeilingInPaint: boolean }
  carpentry: { skirtingHeight: number; deductDoorsFromSkirting: boolean }
  heightOverrides: Record<string, number>
  look: { symbolScale: Record<string, number>; colors: Record<string, string>; sizes: Record<string, Vec3>; bodyColors: Record<string, string> }
  wiring: {
    conduitMM: Record<string, number>; conductors: Record<string, Conductor[]>; underFloor: Record<string, boolean>
    disabled: Record<string, boolean>; slack: number; ceilingDrop: number
  }
  maxRunMeters: number
  maxBends: number
}

export interface Named {
  id: string; title: string; icon?: string; color?: string; trade?: Trade; group?: string; code?: string
  mount?: 'wall' | 'ceiling' | 'floor'; layer?: string; family?: string; rule?: string; height?: number; size?: Vec3
  isSource?: boolean; surface?: 'walls' | 'ceiling' | 'floor'; layers?: string[]; conduit?: number; conductors?: Conductor[]
  underFloor?: boolean; placesItems?: boolean; scaled?: boolean; body?: string
}
export interface LayerInfo {
  id: string; title: string; section: string; color: string; aci: number; lineWeight: number; fill: number; trade?: Trade
}
export interface CatalogData {
  trades: Named[]; layers: Named[]; groups: Named[]; items: Named[]; finishes: Named[]; surfaces: Named[]; statuses: Named[]
  kinds: Named[]; wireColors: Named[]; roles: Named[]; doorRules: Named[]; socketActions: Named[]; planLayers: LayerInfo[]; layer3DRoles: Named[]
}

/** ["l",x,y,x,y] ["p",closed,filled,x,y…] ["c",x,y,r,filled] ["a",x,y,r,start,end] ["t",text,x,y,height,angle,align] */
export type Shape = (string | number)[]

/** The project's layers the page knows by name (the core's ids) */
export const planLayer = {
  floor: 'A-FLOOR', wall: 'A-WALL', column: 'A-COLUMN', stair: 'A-STAIR', door: 'A-DOOR', window: 'A-WINDOW', opening: 'A-OPENING', ceiling: 'A-CEILING', photo: 'A-PHOTO',
  dimension: 'A-DIM', roomText: 'A-ROOM-TEXT', note: 'A-NOTE', object: 'A-OBJECT',
}
export const openingLayer = (kind: OpeningKind) => planLayer[kind]

// Geometry helpers
export const v2 = (x: number, y: number): Vec2 => ({ x, y })
export const add = (a: Vec2, b: Vec2) => v2(a.x + b.x, a.y + b.y)
export const sub = (a: Vec2, b: Vec2) => v2(a.x - b.x, a.y - b.y)
export const mul = (a: Vec2, s: number) => v2(a.x * s, a.y * s)
export const dot = (a: Vec2, b: Vec2) => a.x * b.x + a.y * b.y
export const len = (a: Vec2) => Math.hypot(a.x, a.y)
export const norm = (a: Vec2) => { const l = len(a); return l > 0 ? mul(a, 1 / l) : v2(0, 0) }
export const perp = (a: Vec2) => v2(-a.y, a.x)
export const wallDirection = (w: Wall) => norm(sub(w.end, w.start))

export function segmentDistance(p: Vec2, a: Vec2, b: Vec2): number {
  const d = sub(b, a), l2 = dot(d, d)
  const t = l2 > 0 ? Math.min(1, Math.max(0, dot(sub(p, a), d) / l2)) : 0
  return len(sub(p, add(a, mul(d, t))))
}

export function pointInPolygon(p: Vec2, poly: Vec2[]): boolean {
  let inside = false
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const a = poly[i], b = poly[j]
    if (a.y > p.y !== b.y > p.y && p.x < ((b.x - a.x) * (p.y - a.y)) / (b.y - a.y) + a.x) inside = !inside
  }
  return inside
}

export function centroid(poly: Vec2[]): Vec2 {
  let a = 0, x = 0, y = 0
  for (let i = 0; i < poly.length; i++) {
    const p = poly[i], q = poly[(i + 1) % poly.length], c = p.x * q.y - q.x * p.y
    a += c; x += (p.x + q.x) * c; y += (p.y + q.y) * c
  }
  if (Math.abs(a) < 1e-9) return v2(poly.reduce((s, p) => s + p.x, 0) / poly.length, poly.reduce((s, p) => s + p.y, 0) / poly.length)
  return v2(x / (3 * a), y / (3 * a))
}

export function planBounds(plan: Plan): { min: Vec2; max: Vec2 } {
  const pts = [...plan.walls.flatMap((w) => [w.start, w.end]), ...plan.rooms.flatMap((r) => r.floorPolygon)]
  if (!pts.length) return { min: v2(0, 0), max: v2(1, 1) }
  return {
    min: v2(Math.min(...pts.map((p) => p.x)), Math.min(...pts.map((p) => p.y))),
    max: v2(Math.max(...pts.map((p) => p.x)), Math.max(...pts.map((p) => p.y))),
  }
}
export const totalArea = (plan: Plan) => plan.rooms.reduce((s, r) => s + r.area, 0)
export const maxHeight = (plan: Plan) =>
  plan.rooms.length ? Math.max(...plan.rooms.map((r) => r.height)) : plan.walls.length ? Math.max(...plan.walls.map((w) => w.height)) : 0
export const followsThickness = (w: Wall) => w.thicknessLinked ?? Math.abs(w.thickness - 0.12) < 0.0005
export const followsHeight = (w: Wall) => w.heightLinked ?? false
/** The left-hand direction standing in the room facing the wall */
export const leftDirection = (w: Wall) => perp(w.outward)

export function cornerGaps(plan: Plan, o: Opening): { left: number; right: number } | null {
  const w = plan.walls.find((x) => x.id === o.wallId)
  if (!w) return null
  const start = o.centerOffset - o.width / 2, end = w.length - (o.centerOffset + o.width / 2)
  return dot(wallDirection(w), leftDirection(w)) > 0 ? { left: end, right: start } : { left: start, right: end }
}

export const uuid = () => crypto.randomUUID().toUpperCase()
export const shortId = (prefix: string) => prefix + uuid().slice(0, 4)
export const now = () => new Date().toISOString().replace(/\.\d+Z$/, 'Z')
