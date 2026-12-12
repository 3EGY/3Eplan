// Runs the compiled core in Node on the sample project: node scripts/smoke.mjs <core.wasm>
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { ConsoleStdout, File, OpenFile, WASI } from '@bjorn3/browser_wasi_shim'

const file = process.argv[2] ?? 'public/core.bin'
let code = readFileSync(file)
if (code[0] === 0x1f) code = gunzipSync(code)
const wasi = new WASI([], [], [new OpenFile(new File([])), ConsoleStdout.lineBuffered(console.log), ConsoleStdout.lineBuffered(console.error)], { debug: false })
const { instance } = await WebAssembly.instantiate(code, { wasi_snapshot_preview1: wasi.wasiImport })
wasi.initialize(instance)
const w = instance.exports
const enc = new TextEncoder(), dec = new TextDecoder()
function raw(name, payload) {
  const bytes = payload === undefined ? new Uint8Array() : payload instanceof Uint8Array ? payload : enc.encode(JSON.stringify(payload))
  const n = enc.encode(name), a = w.e3_alloc(n.length)
  new Uint8Array(w.memory.buffer, a, n.length).set(n)
  const b = w.e3_alloc(bytes.length)
  new Uint8Array(w.memory.buffer, b, bytes.length).set(bytes)
  const t = performance.now()
  const kind = w.e3_call(a, n.length, b, bytes.length)
  const ms = performance.now() - t
  const out = new Uint8Array(w.memory.buffer, w.e3_result(), w.e3_result_length()).slice()
  return { kind, out, ms }
}
function call(name, payload) {
  const r = raw(name, payload)
  if (r.kind === 2) throw new Error(name + ': ' + dec.decode(r.out))
  const v = r.kind === 0 ? JSON.parse(dec.decode(r.out)) : r.out
  console.log(name.padEnd(18), `${r.ms.toFixed(0)} ms`.padStart(8), `${r.out.length} bytes`)
  return v
}
function refused(name, payload) {
  const r = raw(name, payload)
  console.log(name.padEnd(18), 'refused:', r.kind === 2 ? dec.decode(r.out) : 'NO')
}
const check = (ok, what) => { if (!ok) { console.error('FAILED:', what); process.exitCode = 1 } }

call('init', { language: 'ar', minutesFromUTC: 120, appVersion: '0', device: 'Web', strings: {} })
const settings = call('settings', {})
check(settings.electrical.switchHeight === 1.2, 'settings')
const cat = call('catalog')
check(cat.items.length > 40 && cat.trades.length === 5, 'catalog')
console.log(cat.trades.map((t) => t.title + ' ' + t.color).join(', '))
check(Object.keys(call('symbols.all')).length === cat.items.length, 'symbols')
const p = call('project.sample', { name: 'شقة تجريبية' })
check(p.plan.rooms.length > 1, 'rooms')
console.log(p.plan.rooms.map((r) => r.name + ' ' + r.area.toFixed(1)).join(', '), p.design.items.length, 'items', p.createdAt)
call('project.open', { project: p })
const d = call('drawing')
console.log(d.layers.length, 'layers', Object.keys(d.shapes).length, 'used', d.stamp.line)
call('symbols', { scale: 60 })
const auto = call('runs.auto', { trade: 'electrical' })
console.log(auto.result)
call('runs.drawing', { scale: 60 })
call('runs.info')
const wall = p.plan.walls[0]
console.log(call('wall.info', { id: wall.id }))
call('wall.op', { id: wall.id, kind: 'move', value: 0.1 })
call('elevation', { id: wall.id })
const mid = { x: (wall.start.x + wall.end.x) / 2, y: (wall.start.y + wall.end.y) / 2 }
console.log(JSON.stringify(call('place.wall', { typeId: 'el.so2', status: 'proposed', ...mid }).result).slice(0, 300))
refused('place.free', { typeId: 'el.lspot', status: 'proposed', x: 500, y: 500 })
for (const t of cat.trades) console.log(t.title, call('takeoff', { trade: t.id }).map((s) => s.title + ' ' + s.rows.length).join(' | '))
call('surfaces')
check(call('export.glb').length > 10000, 'glb')
check(call('export.xlsx').length > 4000, 'xlsx')
check(call('export.dxf').length > 4000, 'dxf')
call('export.obj'); call('export.csv'); call('export.scene'); call('export.trades'); call('export.whitebox:glb'); call('export.whitebox:usda')
const pack = call('package.make')
const opened = call('package.open', pack)
check(opened.project.id === p.id, 'package')
console.log(opened.files)
const room = call('room.add', { name: 'غرفة', width: 4, depth: 3, height: 3, beside: opened.project.plan.rooms[0].id, side: 'down', shift: 20 })
console.log(room.result)
const dxf = call('export.dxf')
const dr = call('drawing.readDXF:a.dxf', dxf)
console.log(dr.drawing.drawing.entities.length, 'entities', dr.drawing.scaleText)
call('drawing.model')
call('drawing.edit', { op: 'move', chosen: [0, 1], x: 1, y: 0 })
if (process.argv.includes('--nodes')) {
  call('project.open', { project: p })
  call('runs.auto', { trade: 'electrical' })
  const glb = call('export.glb:view')
  const n = new DataView(glb.buffer).getUint32(12, true)
  const j = JSON.parse(dec.decode(glb.slice(20, 20 + n)))
  const seen = {}
  for (const x of j.nodes) { const t = x.extras?.type ?? '-'; (seen[t] ??= []).push(x) }
  for (const [t, l] of Object.entries(seen)) console.log(t, l.length, JSON.stringify(l[0]).slice(0, 500))
  console.log(JSON.stringify(j.scenes), j.materials.length, JSON.stringify(j.materials[0]), JSON.stringify(j.meshes[0]).slice(0, 300))
}
