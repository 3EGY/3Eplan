// Projects, their files and settings, kept in the browser (IndexedDB)
import type { Project, Settings } from './model'

const NAME = '3eplan'
let db: IDBDatabase

export interface StoredFile { key: string; project: string; path: string; blob: Blob }
export interface StoredDrawing { id: string; name: string; createdAt: string; updatedAt: string; drawing: any; kind: string; underlay?: Blob; original?: Blob }

export function openStore(): Promise<void> {
  return new Promise((resolve, reject) => {
    const r = indexedDB.open(NAME, 1)
    r.onupgradeneeded = () => {
      const d = r.result
      d.createObjectStore('projects', { keyPath: 'id' })
      d.createObjectStore('files', { keyPath: 'key' }).createIndex('project', 'project')
      d.createObjectStore('drawings', { keyPath: 'id' })
      d.createObjectStore('values')
    }
    r.onsuccess = () => {
      db = r.result
      resolve()
    }
    r.onerror = () => reject(r.error)
  })
}

function run<T>(store: string, mode: IDBTransactionMode, work: (s: IDBObjectStore) => IDBRequest<T> | void): Promise<T> {
  return new Promise((resolve, reject) => {
    const t = db.transaction(store, mode)
    const r = work(t.objectStore(store))
    t.oncomplete = () => resolve(r ? r.result : (undefined as T))
    t.onerror = () => reject(t.error)
    t.onabort = () => reject(t.error)
  })
}

export const allProjects = () => run<Project[]>('projects', 'readonly', (s) => s.getAll())
export const getProject = (id: string) => run<Project | undefined>('projects', 'readonly', (s) => s.get(id))
export const putProject = (p: Project) => run('projects', 'readwrite', (s) => s.put(p))

export async function deleteProject(id: string) {
  await run('projects', 'readwrite', (s) => s.delete(id))
  for (const f of await projectFiles(id)) await run('files', 'readwrite', (s) => s.delete(f.key))
  await run('values', 'readwrite', (s) => s.delete(`thumb/${id}`))
}

export const projectFiles = (id: string) => run<StoredFile[]>('files', 'readonly', (s) => s.index('project').getAll(id))
export const getFile = (project: string, path: string) =>
  run<StoredFile | undefined>('files', 'readonly', (s) => s.get(`${project}/${path}`)).then((f) => f?.blob)
export const putFile = (project: string, path: string, blob: Blob) =>
  run('files', 'readwrite', (s) => s.put({ key: `${project}/${path}`, project, path, blob } satisfies StoredFile))
export const deleteFile = (project: string, path: string) => run('files', 'readwrite', (s) => s.delete(`${project}/${path}`))

export const allDrawings = () => run<StoredDrawing[]>('drawings', 'readonly', (s) => s.getAll())
export const getDrawing = (id: string) => run<StoredDrawing | undefined>('drawings', 'readonly', (s) => s.get(id))
export const putDrawing = (d: StoredDrawing) => run('drawings', 'readwrite', (s) => s.put(d))
export async function deleteDrawing(id: string) {
  await run('drawings', 'readwrite', (s) => s.delete(id))
  await run('values', 'readwrite', (s) => s.delete(`thumb/${id}`))
}

export const getValue = <T>(key: string) => run<T | undefined>('values', 'readonly', (s) => s.get(key))
export const putValue = (key: string, value: unknown) => run('values', 'readwrite', (s) => s.put(value, key))

export const deleteValue = (key: string) => run('values', 'readwrite', (s) => s.delete(key))
/** Every value whose key starts so */
export const valuesUnder = <T>(prefix: string) => run<T[]>('values', 'readonly', (s) => s.getAll(IDBKeyRange.bound(prefix, prefix + '\uffff')))

export const loadSettings = () => getValue<Settings>('settings')
export const saveSettings = (s: Settings) => putValue('settings', s)
