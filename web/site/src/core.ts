// The app's Swift core, compiled to WebAssembly (web/core). One function: call(name, payload).
import { core as coreHash } from './generated/version.json'
import { ConsoleStdout, File as WasiFile, OpenFile, WASI } from '@bjorn3/browser_wasi_shim'
import { appVersion, lang, strings } from './i18n'
import type { CatalogData, Project, Settings, Shape } from './model'

interface Exports {
  memory: WebAssembly.Memory
  e3_alloc(n: number): number
  e3_free(p: number): void
  e3_call(name: number, nameLength: number, payload: number, payloadLength: number): number
  e3_result(): number
  e3_result_length(): number
}

/** A message from the core, shown to the user as it is */
export class CoreError extends Error {}

let wasm: Exports
let compiled: WebAssembly.Module
const encoder = new TextEncoder()
const decoder = new TextDecoder()
/** What to load again if the core stops */
let state: { settings?: Settings; project?: () => Project | null } = {}

async function instantiate() {
  const wasi = new WASI([], [], [
    new OpenFile(new WasiFile([])),
    ConsoleStdout.lineBuffered((m) => console.log(m)),
    ConsoleStdout.lineBuffered((m) => console.warn(m)),
  ], { debug: false })
  const instance = await WebAssembly.instantiate(compiled, { wasi_snapshot_preview1: wasi.wasiImport })
  wasi.initialize(instance as unknown as Parameters<typeof wasi.initialize>[0])
  wasm = instance.exports as unknown as Exports
  call('init', { language: lang, minutesFromUTC: -new Date().getTimezoneOffset(), appVersion, device: 'Web', strings })
  if (state.settings) call('settings', { settings: state.settings })
  const p = state.project?.()
  if (p) call('project.open', { project: p })
  for (const again of onStart) again()
}

/** What else to hand the core again when it starts anew */
const onStart: (() => void)[] = []
export const onCoreStart = (again: () => void) => { onStart.push(again) }

/** The core is one compressed file (WebAssembly, gzip), kept by the browser's cache */
export async function loadCore(progress?: (fraction: number) => void) {
  const response = await fetch(new URL(`./core.bin?v=${coreHash}`, document.baseURI))
  if (!response.ok || !response.body) throw new Error(`core.bin: ${response.status}`)
  const total = Number(response.headers.get('content-length') ?? 0)
  const reader = response.body.getReader()
  const chunks: Uint8Array[] = []
  let done = 0
  for (;;) {
    const r = await reader.read()
    if (r.done) break
    chunks.push(r.value)
    done += r.value.length
    if (progress) progress(Math.min(0.95, done / (total || 3500000)))
  }
  // Some servers hand it over already decompressed
  const packed = chunks[0]?.[0] === 0x1f && (chunks[0][1] ?? 0x8b) === 0x8b
  const blob = new Blob(chunks as BlobPart[])
  const stream = packed ? blob.stream().pipeThrough(new DecompressionStream('gzip')) : blob.stream()
  compiled = await WebAssembly.compile(await new Response(stream).arrayBuffer())
  await instantiate()
}

function put(bytes: Uint8Array): number {
  const p = wasm.e3_alloc(bytes.length)
  new Uint8Array(wasm.memory.buffer, p, bytes.length).set(bytes)
  return p
}

function raw(name: string, payload: Uint8Array): { kind: number; bytes: Uint8Array } {
  try {
    const n = encoder.encode(name)
    const a = put(n)
    const b = put(payload)
    const kind = wasm.e3_call(a, n.length, b, payload.length)
    wasm.e3_free(a)
    wasm.e3_free(b)
    const bytes = new Uint8Array(wasm.memory.buffer, wasm.e3_result(), wasm.e3_result_length()).slice()
    if (kind === 2) throw new CoreError(decoder.decode(bytes))
    return { kind, bytes }
  } catch (e) {
    if (e instanceof WebAssembly.RuntimeError) {
      // The core stopped: start it again with the same settings and project
      console.error('core stopped in', name, e)
      void instantiate()
    }
    throw e
  }
}

const empty = new Uint8Array(0)

export function call<T = any>(name: string, payload?: unknown): T {
  const { bytes } = raw(name, payload === undefined ? empty : encoder.encode(JSON.stringify(payload)))
  return JSON.parse(decoder.decode(bytes)) as T
}

/** A call answering with a file */
export function callBytes(name: string, payload?: unknown): Uint8Array {
  return raw(name, payload === undefined ? empty : encoder.encode(JSON.stringify(payload))).bytes
}

/** A call given a file */
export function callWithBytes<T = any>(name: string, payload: Uint8Array): T {
  return JSON.parse(decoder.decode(raw(name, payload).bytes)) as T
}

export function keepCore(s: typeof state) {
  state = { ...state, ...s }
}

// MARK: - The catalog

export let catalog: CatalogData
export let symbols: Record<string, Shape[]> = {}
const byId = new Map<string, CatalogData['items'][number]>()

export function loadCatalog() {
  catalog = call<CatalogData>('catalog')
  symbols = call('symbols.all')
  byId.clear()
  for (const i of catalog.items) byId.set(i.id, i)
}

export const itemType = (id: string) => byId.get(id) ?? catalog.items[0]
export const tradeInfo = (id: string) => catalog.trades.find((t) => t.id === id) ?? catalog.trades[0]
export const layerInfo = (id: string) => catalog.layers.find((l) => l.id === id)
export const layerTrade = (id: string) => layerInfo(id)?.trade
export const layerColor = (id: string) => layerInfo(id)?.color ?? '#595959'
export const groupsOf = (trade: string) => catalog.groups.filter((g) => g.trade === trade)
export const itemsIn = (group: string) => catalog.items.filter((i) => i.group === group)
