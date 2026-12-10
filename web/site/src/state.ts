// What is open now: the settings, the project and its undo steps
import { signal } from '@preact/signals'
import { call, keepCore, loadCatalog } from './core'
import type { Design, Plan, Project, Settings } from './model'
import { now } from './model'
import * as store from './store'
import { closeOverlays } from './ui'

export const settings = signal<Settings>(null as unknown as Settings)
export const projects = signal<Project[]>([])
export const drawings = signal<store.StoredDrawing[]>([])
export const route = signal<string[]>([])

export function go(path: string, replace = false) {
  if (replace) history.replaceState(null, '', '#' + path)
  else location.hash = path
  readRoute()
}
export function readRoute() {
  const next = location.hash.replace(/^#\/?/, '').split('/').filter(Boolean).map(decodeURIComponent)
  if (next.join('/') === route.value.join('/')) return
  closeOverlays()
  route.value = next
}

export async function loadAll() {
  const saved = await store.loadSettings()
  settings.value = call<Settings>('settings', saved ? { settings: saved } : {})
  keepCore({ settings: settings.value, project: () => session.value?.project ?? null })
  loadCatalog()
  await refresh()
}

export async function refresh() {
  projects.value = (await store.allProjects()).sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
  drawings.value = (await store.allDrawings()).sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
}

export function setSettings(change: (s: Settings) => void) {
  const next = structuredClone(settings.value)
  change(next)
  const before = settings.value
  settings.value = call<Settings>('settings', { settings: next })
  keepCore({ settings: settings.value })
  void store.saveSettings(settings.value)
  // Colours are part of the catalog
  if (JSON.stringify(before.look) !== JSON.stringify(settings.value.look)) loadCatalog()
  const s = session.value
  if (!s) return
  if (JSON.stringify(before.building) !== JSON.stringify(settings.value.building)) {
    try { s.call('wall.follow') } catch { /* nothing follows */ }
  }
  if (next.maxRunMeters !== before.maxRunMeters || next.maxBends !== before.maxBends) {
    s.call('runs.limits', { maxRunMeters: next.maxRunMeters, maxBends: next.maxBends })
  }
  s.rev.value++
}

interface Step { plan: Plan; design: Design }

/** The open project: edits go through here so that the core, the store and undo agree */
export class Session {
  project: Project
  rev = signal(0)
  saved = signal(true)
  private past: Step[] = []
  private future: Step[] = []
  private timer = 0

  constructor(project: Project) {
    this.project = call<Project>('project.open', { project })
  }

  get plan() { return this.project.plan }
  get design() { return this.project.design }

  private remember() {
    this.past.push({ plan: this.project.plan, design: this.project.design })
    if (this.past.length > 80) this.past.shift()
    this.future = []
  }

  private changed() {
    this.project = { ...this.project, updatedAt: now() }
    this.rev.value++
    this.saved.value = false
    clearTimeout(this.timer)
    this.timer = window.setTimeout(() => void this.save(), 400)
  }

  async save() {
    clearTimeout(this.timer)
    await store.putProject(this.project)
    this.saved.value = true
    projects.value = [this.project, ...projects.value.filter((p) => p.id !== this.project.id)]
  }

  /** A call of the core that may change the plan or the design; its change is one undo step */
  call<R = any>(name: string, payload?: unknown, remember = true): R {
    const out = call<{ plan?: Plan; design?: Design; result?: R }>(name, payload)
    if (out.plan || out.design) {
      if (remember) this.remember()
      this.project = { ...this.project, plan: out.plan ?? this.plan, design: out.design ?? this.design }
      this.changed()
    }
    return out.result as R
  }

  /** A change made in the page */
  edit(change: (p: { plan: Plan; design: Design; name: string }) => void, options: { remember?: boolean; recompute?: boolean } = {}) {
    const next = { plan: structuredClone(this.plan), design: structuredClone(this.design), name: this.project.name }
    change(next)
    if (options.remember !== false) this.remember()
    const out = call<{ plan?: Plan; design?: Design }>('set', { ...next, recompute: options.recompute })
    next.plan.meta.projectName = next.name
    this.project = { ...this.project, name: next.name, plan: out.plan ?? next.plan, design: out.design ?? next.design }
    this.changed()
  }

  /** Back to a plan and design kept earlier (dragging, cancelling) */
  restore(step: Step, remember = false) {
    if (remember) this.remember()
    call('set', step)
    this.project = { ...this.project, plan: step.plan, design: step.design }
    this.changed()
  }
  snapshot(): Step { return { plan: this.plan, design: this.design } }

  get canUndo() { return this.past.length > 0 }
  get canRedo() { return this.future.length > 0 }
  undo() {
    const step = this.past.pop()
    if (!step) return
    this.future.push(this.snapshot())
    this.restore(step)
  }
  redo() {
    const step = this.future.pop()
    if (!step) return
    this.past.push(this.snapshot())
    this.restore(step)
  }
  /** The step before the last change, kept as one undo step while dragging */
  mark() { this.remember() }
}

export const session = signal<Session | null>(null)

export async function openProject(id: string): Promise<boolean> {
  if (session.value?.project.id === id) return true
  await closeProject()
  const p = await store.getProject(id)
  if (!p) return false
  session.value = new Session(p)
  return true
}

export async function closeProject() {
  const s = session.value
  if (!s) return
  if (!s.saved.value) await s.save()
  session.value = null
}

export async function addProject(p: Project) {
  await store.putProject(p)
  await refresh()
}
