// Opening project files (.3EQTO) and drawings, and saving project files
import { call, callBytes, callWithBytes } from './core'
import { tr } from './i18n'
import type { Project } from './model'
import { now, uuid } from './model'
import { addProject, go, projects, refresh, session } from './state'
import * as store from './store'
import { ask, busy, errorText, message, pickFiles, saveFile } from './ui'

const types: Record<string, string> = { jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', heic: 'image/heic', webp: 'image/webp' }
const typeOf = (path: string) => types[path.split('.').pop()?.toLowerCase() ?? ''] ?? 'application/octet-stream'
const extension = (name: string) => name.split('.').pop()?.toLowerCase() ?? ''
const isLight = (name: string) => ['ies', 'ldt', 'idt'].includes(extension(name))
export const isDrawingFile = (name: string) => ['dxf', 'pdf', 'png', 'jpg', 'jpeg', 'webp', 'bmp', 'gif', 'heic'].includes(extension(name))

export const pickProjectFile = async () => {
  const [f] = await pickFiles('.3EQTO,.3eqto,.zip,application/octet-stream,application/zip')
  if (f) await openFile(f)
}
export const pickDrawing = async () => {
  const [f] = await pickFiles('.dxf,.pdf,image/*')
  if (f) await openFile(f)
}

/** Lighting files go to their library, and it opens to show them */
async function openLights(files: File[]) {
  const { importLights, openLibrary } = await import('./ies')
  if ((await importLights(files)).length) openLibrary()
}

export async function openFile(file: File) {
  if (isLight(file.name)) return openLights([file])
  if (isDrawingFile(file.name)) {
    const { importDrawing } = await import('./drawings')
    await importDrawing(file)
    return
  }
  if (!['3eqto', 'zip'].includes(extension(file.name))) {
    await message('3Eplan', tr('3Eplan can’t open this kind of file.', 'لا يستطيع 3Eplan فتح هذا النوع من الملفات.'))
    return
  }
  await session.value?.save()
  const opened = await busy(tr('Opening the project file…', 'جاري فتح ملف المشروع…'), async () => {
    const bytes = new Uint8Array(await file.arrayBuffer())
    try {
      const out = callWithBytes<{ project: Project; files: string[] }>('package.open', bytes)
      const files = out.files.map((path, i) => ({ path, data: callBytes(`package.file:${i}`) }))
      call('files.clear')
      return { project: out.project, files }
    } catch (e) {
      throw new Error(tr('Couldn’t open the file: ', 'تعذّر فتح الملف: ') + errorText(e))
    }
  })
  if (!opened) return
  const existing = projects.value.find((p) => p.id === opened.project.id)
  let project = opened.project
  if (existing) {
    const choice = await ask(
      tr('This project is already on the device', 'هذا المشروع موجود بالفعل على الجهاز'),
      tr(`“${existing.name}” is already here. Replace it with the one in the file, or keep both?`, `المشروع «${existing.name}» موجود بالفعل. تستبدله بالموجود في الملف، أم تحتفظ بالاثنين؟`),
      [{ label: tr('Keep both', 'احتفظ بالاثنين') }, { label: tr('Replace', 'استبدله'), danger: true }, { label: tr('Cancel', 'إلغاء'), cancel: true }])
    if (choice < 0) return
    if (choice === 0) project = { ...project, id: uuid(), name: project.name + tr(' (copy)', ' (نسخة)') }
    else await store.deleteProject(existing.id)
  }
  if (session.value?.project.id === project.id) session.value = null
  for (const f of opened.files) await store.putFile(project.id, f.path, new Blob([f.data as BlobPart], { type: typeOf(f.path) }))
  await addProject({ ...project, updatedAt: existing && project.id === existing.id ? now() : project.updatedAt })
  go(`/p/${project.id}`)
}

/** Makes a project the core's open one for a moment (from the home page) */
export function withProject<T>(project: Project, work: () => T): T {
  const open = session.value?.project
  if (open?.id !== project.id) call('project.open', { project })
  try {
    return work()
  } finally {
    if (open && open.id !== project.id) call('project.open', { project: open })
  }
}

/** The project with its photos as one .3EQTO file, as shared by the phone app */
export async function shareProjectFile(project: Project) {
  await busy(tr('Making the project file…', 'جاري تجهيز ملف المشروع…'), async () => {
    const files = await store.projectFiles(project.id)
    const loaded = await Promise.all(files.map(async (f) => ({ path: f.path, data: new Uint8Array(await f.blob.arrayBuffer()) })))
    const { data, name } = withProject(project, () => {
      call('files.clear')
      for (const f of loaded) callWithBytes(`files.add:${f.path}`, f.data)
      return { data: callBytes('package.make'), name: call<{ fileBase: string }>('stamp').fileBase }
    })
    saveFile(data, `${name}.3EQTO`)
  })
}

export async function removeProject(project: Project) {
  if (session.value?.project.id === project.id) session.value = null
  await store.deleteProject(project.id)
  await refresh()
}

/** Files dropped anywhere on the page */
export function installDrop(open: (f: File) => Promise<void>) {
  let depth = 0
  const has = (e: DragEvent) => [...(e.dataTransfer?.types ?? [])].includes('Files')
  const show = (on: boolean) => {
    document.body.classList.toggle('dropping', on)
    document.body.dataset.drop = tr('Drop the file here to open it', 'أفلت الملف هنا لفتحه')
  }
  window.addEventListener('dragenter', (e) => { if (has(e)) { e.preventDefault(); depth++; show(true) } })
  window.addEventListener('dragover', (e) => { if (has(e)) e.preventDefault() })
  window.addEventListener('dragleave', (e) => { if (has(e) && --depth <= 0) { depth = 0; show(false) } })
  window.addEventListener('drop', (e) => {
    if (!has(e)) return
    // Already taken by what it was dropped on
    const taken = e.defaultPrevented
    e.preventDefault()
    depth = 0
    show(false)
    const files = [...(e.dataTransfer?.files ?? [])]
    if (taken || !files.length) return
    if (files.length > 1 && files.every((f) => isLight(f.name))) void openLights(files)
    else void open(files[0])
  })
}
