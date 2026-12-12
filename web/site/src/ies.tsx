// The lighting library: IES and EULUMDAT (.ldt) files kept in this browser, and what each one's light looks like
import { signal } from '@preact/signals'
import type { ComponentChildren } from 'preact'
import { useEffect, useState } from 'preact/hooks'
import { call, callBytes, callWithBytes, onCoreStart } from './core'
import { tr } from './i18n'
import type { Session } from './state'
import * as store from './store'
import { attempt, Badge, busy, cls, confirmDelete, Empty, errorText, Icon, IconButton, message, openMenu, openSheet, pickFiles, Row, saveFile, Section, Sheet, toast } from './ui'

export interface Curve { gamma: number[]; c0: number[]; c180: number[]; c90: number[]; c270: number[]; peak: number }
export interface LightFile {
  id: string; name: string; maker: string; code: string; lamp: string; format: 'ies' | 'ldt' | 'made'; lumens: number; watts: number
  beam: number; field: number; kelvin?: number; cri?: number; length: number; width: number; curve: Curve
}
interface Stored { id: string; blob: Blob; addedAt: string }

/** Files of the library, read by the core */
export const library = signal<LightFile[]>([])
/** Files that came with the open project and are not in the library */
const guests = signal<LightFile[]>([])
const bytesOf = new Map<string, Uint8Array>()

onCoreStart(() => {
  for (const [id, bytes] of bytesOf) attempt(() => callWithBytes(`ies.add:${id}`, bytes))
})

let loading: Promise<void> | null = null
export function loadLibrary(): Promise<void> {
  loading ??= (async () => {
    const files: LightFile[] = []
    for (const f of await store.valuesUnder<Stored>('ies/')) {
      try {
        const bytes = new Uint8Array(await f.blob.arrayBuffer())
        files.push(callWithBytes<LightFile>(`ies.add:${f.id}`, bytes))
        bytesOf.set(f.id, bytes)
      } catch (e) {
        console.warn('lighting file', f.id, e)
      }
    }
    library.value = files.sort(byName)
  })()
  return loading
}

const byName = (a: LightFile, b: LightFile) => a.name.localeCompare(b.name)

/** The library and the lighting files kept with a project */
export async function loadLights(project: string): Promise<void> {
  await loadLibrary()
  const out: LightFile[] = []
  for (const f of await store.projectFiles(project)) {
    if (!f.path.startsWith('ies/')) continue
    const id = f.path.slice(4)
    if (library.value.some((x) => x.id === id)) continue
    try {
      const bytes = new Uint8Array(await f.blob.arrayBuffer())
      out.push(callWithBytes<LightFile>(`ies.add:${id}`, bytes))
      bytesOf.set(id, bytes)
    } catch (e) {
      console.warn('lighting file', id, e)
    }
  }
  guests.value = out
}

let made: LightFile[] | null = null
export const builtIn = (): LightFile[] => (made ??= call<LightFile[]>('ies.builtin'))
export const lightFile = (id: string): LightFile | undefined => [...library.value, ...guests.value, ...builtIn()].find((f) => f.id === id)

/** Keeps a file that a lamp uses with the project, so that it goes along with it */
export async function keepWithProject(project: string, id: string) {
  const bytes = bytesOf.get(id)
  if (bytes) await store.putFile(project, `ies/${id}`, new Blob([bytes as BlobPart]))
}

async function add(id: string, bytes: Uint8Array): Promise<LightFile> {
  const f = callWithBytes<LightFile>(`ies.add:${id}`, bytes)
  await store.putValue(`ies/${id}`, { id, blob: new Blob([bytes as BlobPart]), addedAt: new Date().toISOString() } satisfies Stored)
  bytesOf.set(id, bytes)
  library.value = [...library.value.filter((x) => x.id !== id), f].sort(byName)
  guests.value = guests.value.filter((x) => x.id !== id)
  return f
}

export const isLightFile = (name: string) => /\.(ies|ldt|idt)$/i.test(name)

/** Takes files into the library; a ZIP gives all the lighting files in it */
export async function importLights(files: File[]): Promise<LightFile[]> {
  if (!files.length) return []
  await loadLibrary()
  const added: LightFile[] = [], refused: string[] = []
  await busy(tr('Reading the lighting files…', 'جارٍ قراءة ملفات الإضاءة…'), async () => {
    for (const f of files) {
      const bytes = new Uint8Array(await f.arrayBuffer())
      try {
        if (/\.zip$/i.test(f.name)) {
          const names = callWithBytes<string[]>('ies.zip', bytes)
          if (!names.length) refused.push(f.name)
          for (const [i, path] of names.entries()) {
            const name = path.split('/').pop()!
            try {
              added.push(await add(name, callBytes(`ies.entry:${i}`)))
            } catch (e) {
              refused.push(`${name}: ${errorText(e)}`)
            }
          }
        } else added.push(await add(f.name, bytes))
      } catch (e) {
        refused.push(`${f.name}: ${errorText(e)}`)
      }
    }
  })
  if (added.length) toast(tr(`Added to the library: ${added.length}`, `أُضيف إلى المكتبة: ${added.length}`))
  if (refused.length) void message(tr('Some files were not added', 'ملفات لم تُضف'), refused.slice(0, 8).join('\n'))
  return added
}

const accepted = '.ies,.ldt,.idt,.zip,.IES,.LDT,.IDT,.ZIP'
const pickLights = () => pickFiles(accepted, true).then(importLights)

async function remove(f: LightFile) {
  if (!(await confirmDelete(tr(`Delete “${f.name}” from the library?`, `حذف «${f.name}» من المكتبة؟`), tr('Projects that use it keep their own copy.', 'المشاريع التي تستخدمه تحتفظ بنسختها.')))) return false
  await store.deleteValue(`ies/${f.id}`)
  library.value = library.value.filter((x) => x.id !== f.id)
  return true
}

// MARK: - Pictures

/** How a lamp's light spreads: straight down at the bottom, its length's plane full and the other one dashed */
export function Polar({ curve, size = 64, color = '#ffb43d', labels }: { curve: Curve; size?: number; color?: string; labels?: boolean }) {
  const r = size / 2 - (labels ? 12 : 3), m = size / 2
  const top = Math.max(curve.peak, 1e-9)
  const line = (right: number[], left: number[]) => {
    const at = (v: number, g: number, side: number) => {
      const a = (g * Math.PI) / 180
      return `${(m + side * Math.sin(a) * (v / top) * r).toFixed(1)},${(m + Math.cos(a) * (v / top) * r).toFixed(1)}`
    }
    const a = right.map((v, i) => at(v, curve.gamma[i], 1)), b = left.map((v, i) => at(v, curve.gamma[i], -1)).reverse()
    return [...a, ...b].join(' ')
  }
  return (
    <svg class="polar" width={size} height={size} viewBox={`0 0 ${size} ${size}`} direction="ltr" aria-hidden="true">
      {[0.5, 1].map((k) => <circle cx={m} cy={m} r={r * k} fill="none" stroke="currentColor" stroke-opacity=".18" />)}
      {[0, 45, 90, 135].map((a) => {
        const x = Math.sin((a * Math.PI) / 180) * r, y = Math.cos((a * Math.PI) / 180) * r
        return <line x1={m - x} y1={m - y} x2={m + x} y2={m + y} stroke="currentColor" stroke-opacity=".12" />
      })}
      <polygon points={line(curve.c0, curve.c180)} fill={color} fill-opacity=".28" stroke={color} stroke-width="1.6" stroke-linejoin="round" />
      <polygon points={line(curve.c90, curve.c270)} fill="none" stroke={color} stroke-width="1.2" stroke-dasharray="3 2.5" stroke-linejoin="round" />
      {labels && <>
        <text x={m} y={size - 1} text-anchor="middle" font-size="9" fill="currentColor" opacity=".6">0°</text>
        <text x={size - 1} y={m - 3} text-anchor="end" font-size="9" fill="currentColor" opacity=".6">90°</text>
        <text x={m + 3} y={m - r / 2 - 1} font-size="8" fill="currentColor" opacity=".5">{Math.round(top / 2)}</text>
        <text x={m + 3} y={m - r + 8} font-size="8" fill="currentColor" opacity=".5">{Math.round(top)} cd</text>
      </>}
    </svg>
  )
}

const degrees = (v: number) => (v >= 355 ? tr('all around', 'كل الاتجاهات') : `${Math.round(v)}°`)

const detail = (f: LightFile) => [
  f.maker !== '3Eplan' && f.maker, `${Math.round(f.lumens)} ${tr('lm', 'لومن')}`, f.watts > 0 && `${+f.watts.toFixed(1)} ${tr('W', 'واط')}`, degrees(f.beam),
].filter(Boolean).join(' · ')

// MARK: - The library's sheet

/** `pick`: choosing a file for a lamp */
export const openLibrary = (pick?: (f: LightFile) => void, chosen?: string) =>
  openSheet((close) => <LibrarySheet close={close} pick={pick && ((f) => { close(); pick(f) })} chosen={chosen} />)

function LibrarySheet({ close, pick, chosen }: { close: () => void; pick?: (f: LightFile) => void; chosen?: string }) {
  const [over, setOver] = useState(false)
  const [find, setFind] = useState('')
  useEffect(() => { void loadLibrary() }, [])
  const words = find.trim().toLowerCase()
  const match = (f: LightFile) => !words || [f.name, f.maker, f.code, f.id].some((t) => t.toLowerCase().includes(words))
  const mine = [...library.value, ...guests.value].filter(match), ready = builtIn().filter(match)
  const row = (f: LightFile) => (
    <div class="lightrow" key={f.id}>
      <button class="row" onClick={() => (pick ? pick(f) : openFile(f))}>
        <Polar curve={f.curve} size={52} />
        <span class="rowlabel"><span dir="auto">{f.name}</span><small>{detail(f)}</small></span>
        {f.format !== 'made' && <Badge>{f.format.toUpperCase()}</Badge>}
        {chosen === f.id && <span class="tick"><Icon name="check" size={18} /></span>}
      </button>
      <IconButton icon={f.format === 'made' ? 'info' : 'more'} label={tr('More', 'المزيد')} onClick={(e) => (f.format === 'made' ? openFile(f) : fileMenu(e, f))} />
    </div>
  )
  const folder = () => {
    const input = document.createElement('input')
    input.type = 'file'
    ;(input as any).webkitdirectory = true
    input.onchange = () => void importLights([...(input.files ?? [])].filter((x) => isLightFile(x.name)))
    input.click()
  }
  return (
    <Sheet title={tr('Lighting library (IES)', 'مكتبة الإضاءة (IES)')} close={close} wide tall>
      <div class={cls('dropzone', over && 'over')} onDragOver={(e) => { e.preventDefault(); setOver(true) }} onDragLeave={() => setOver(false)}
        onDrop={(e) => { e.preventDefault(); setOver(false); void importLights([...(e.dataTransfer?.files ?? [])]) }}>
        <div class="hrow">
          <button class="btn primary" onClick={() => void pickLights()}><Icon name="upload" size={18} />{tr('Import files', 'استيراد ملفات')}</button>
          <button class="btn" onClick={folder}><Icon name="folder" size={18} />{tr('Import a folder', 'استيراد مجلد')}</button>
        </div>
        <p class="note">{tr('IES or LDT files from the lamp’s maker (or a ZIP of them). You can drop them here.', 'ملفات IES أو LDT من موقع الشركة المصنّعة للمبة (أو ملف ZIP بها). ويمكنك سحبها وإفلاتها هنا.')}</p>
      </div>
      {(library.value.length > 4 || find) && <div class="findrow"><Icon name="search" size={17} /><input class="field wide" dir="auto" value={find} placeholder={tr('Search', 'بحث')} onInput={(e) => setFind(e.currentTarget.value)} /></div>}
      <Section title={tr('My files', 'ملفاتي')}>
        {mine.length ? mine.map(row) : <Empty icon="library" title={tr('No files yet', 'لا توجد ملفات بعد')} text={tr('Import IES or LDT files and choose them for the lamps of any project.', 'استورد ملفات IES أو LDT ثم اخترها للمبات أي مشروع.')} />}
      </Section>
      <Section title={tr('Ready-made', 'جاهزة')} footer={pick ? undefined : tr('Tap a file to see how its light spreads.', 'اضغط على أي ملف لعرض شكل انتشار ضوئه.')}>{ready.map(row)}</Section>
    </Sheet>
  )
}

function fileMenu(e: MouseEvent, f: LightFile, done?: () => void) {
  openMenu(e, [
    !done && { label: tr('Details', 'التفاصيل'), icon: 'info', action: () => openFile(f) },
    { label: tr('Save a copy (.ies)', 'حفظ نسخة (‎.ies)'), icon: 'download', action: () => saveIES(f) },
    library.value.some((x) => x.id === f.id) && { label: tr('Delete', 'حذف'), icon: 'trash', danger: true, action: () => void remove(f).then((ok) => { if (ok) done?.() }) },
  ])
}

function saveIES(f: LightFile) {
  const bytes = f.format === 'ies' ? bytesOf.get(f.id) : undefined
  const data = bytes ?? attempt(() => callBytes(`ies.text:${f.id}`))
  if (data) saveFile(data, f.id.replace(/^std:/, '').replace(/\.(ies|ldt|idt)$/i, '') + '.ies')
}

function openFile(f: LightFile) {
  const rows: [string, ComponentChildren][] = []
  const add = (label: string, value: ComponentChildren | undefined | false) => { if (value) rows.push([label, value]) }
  add(tr('Maker', 'الشركة'), f.maker)
  add(tr('Code', 'الكود'), f.code)
  add(tr('Lamp', 'اللمبة'), f.lamp)
  add(tr('Light', 'شدة الإضاءة'), `${Math.round(f.lumens)} ${tr('lm', 'لومن')}`)
  add(tr('Power', 'القدرة'), f.watts > 0 && `${+f.watts.toFixed(1)} ${tr('W', 'واط')}`)
  add(tr('Efficacy', 'الكفاءة'), f.watts > 0 && `${Math.round(f.lumens / f.watts)} ${tr('lm/W', 'لومن/واط')}`)
  add(tr('Colour of light', 'لون الضوء'), f.kelvin && `${f.kelvin} K`)
  add('CRI', f.cri && String(f.cri))
  add(tr('Beam angle', 'زاوية الضوء'), degrees(f.beam))
  add(tr('Spread', 'انتشار الضوء'), degrees(f.field))
  add(tr('Strongest', 'أعلى شدة'), `${Math.round(f.curve.peak)} ${tr('cd', 'كانديلا')}`)
  openSheet((close) => (
    <Sheet title={f.name} close={close} right={<IconButton icon="more" label={tr('More', 'المزيد')} onClick={(e) => fileMenu(e, f, close)} />}>
      <div class="polarcard"><Polar curve={f.curve} size={240} labels /></div>
      <Section>{rows.map(([label, value]) => <Row key={label} label={label} detail={<span dir="auto">{value}</span>} />)}</Section>
    </Sheet>
  ))
}

/** A file for the lamps of a project */
export function chooseFile(s: Session, chosen: string | undefined, take: (id: string) => void) {
  openLibrary((f) => {
    void keepWithProject(s.project.id, f.id)
    take(f.id)
  }, chosen)
}
