import { signal } from '@preact/signals'
import type { ComponentChildren, CSSProperties, TargetedPointerEvent } from 'preact'
import { useEffect, useRef, useState } from 'preact/hooks'
import { cm, isArabic, parseNumber, tr, unit } from './i18n'
import { iconNode } from './icons'

export const cls = (...names: (string | false | null | undefined)[]) => names.filter(Boolean).join(' ')

export function Icon({ name, size = 20, stroke = 2 }: { name: string; size?: number; stroke?: number }) {
  return (
    <svg class="icon" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width={stroke} stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      {iconNode(name).map(([Tag, attrs]: any) => <Tag {...attrs} />)}
    </svg>
  )
}

/** Forward and back follow the reading direction */
export const forwardIcon = isArabic ? 'chevronLeft' : 'chevronRight'
export const backIcon = isArabic ? 'chevronRight' : 'chevronLeft'

// MARK: - Bars and pages

export function NavBar({ title, back, left, right }: { title: ComponentChildren; back?: () => void; left?: ComponentChildren; right?: ComponentChildren }) {
  return (
    <header class="navbar">
      <div class="side">
        {back && <button class="iconbtn" onClick={back} aria-label={tr('Back', 'رجوع')}><Icon name={backIcon} size={24} /></button>}
        {left}
      </div>
      <h1>{title}</h1>
      <div class="side end">{right}</div>
    </header>
  )
}

export function IconButton({ icon, label, onClick, disabled, active, size }: { icon: string; label: string; onClick: (e: MouseEvent) => void; disabled?: boolean; active?: boolean; size?: number }) {
  return <button class={cls('iconbtn', active && 'on')} title={label} aria-label={label} disabled={disabled} onClick={onClick as any}><Icon name={icon} size={size} /></button>
}

// MARK: - Forms

export function Section({ title, footer, children }: { title?: ComponentChildren; footer?: ComponentChildren; children?: ComponentChildren }) {
  return (
    <section class="group">
      {title && <h2>{title}</h2>}
      <div class="card">{children}</div>
      {footer && <p class="footer">{footer}</p>}
    </section>
  )
}

export function Row({ label, icon, color, detail, children, onClick, chevron, danger, disabled, selected }: {
  label?: ComponentChildren; icon?: string; color?: string; detail?: ComponentChildren; children?: ComponentChildren
  onClick?: (e: MouseEvent) => void; chevron?: boolean; danger?: boolean; disabled?: boolean; selected?: boolean
}) {
  const body = (
    <>
      {icon && <span class="rowicon" style={color ? { color } : undefined}><Icon name={icon} /></span>}
      <span class="rowlabel">{label}</span>
      {detail !== undefined && <span class="detail">{detail}</span>}
      {children}
      {selected && <span class="tick"><Icon name="check" size={18} /></span>}
      {chevron && <span class="chev"><Icon name={forwardIcon} size={17} /></span>}
    </>
  )
  return onClick
    ? <button class={cls('row', danger && 'danger')} disabled={disabled} onClick={onClick as any}>{body}</button>
    : <div class={cls('row', danger && 'danger')}>{body}</div>
}

export function Toggle({ label, value, onChange, disabled }: { label: ComponentChildren; value: boolean; onChange: (v: boolean) => void; disabled?: boolean }) {
  return (
    <label class={cls('row', 'clickable', disabled && 'off')}>
      <span class="rowlabel">{label}</span>
      <input type="checkbox" class="switch" checked={value} disabled={disabled} onChange={(e) => onChange(e.currentTarget.checked)} />
    </label>
  )
}

export function Segmented<T extends string | number>({ value, options, onChange, small, ltr }: { value: T; options: [T, ComponentChildren][]; onChange: (v: T) => void; small?: boolean; ltr?: boolean }) {
  return (
    <div class={cls('segmented', small && 'small')} role="tablist" dir={ltr ? 'ltr' : undefined}>
      {options.map(([v, title]) => <button role="tab" aria-selected={v === value} class={v === value ? 'on' : ''} onClick={() => onChange(v)}>{title}</button>)}
    </div>
  )
}

export function Select({ label, value, options, onChange, disabled }: { label?: ComponentChildren; value: string; options: [string, string][]; onChange: (v: string) => void; disabled?: boolean }) {
  const select = (
    <span class="select">
      <select value={value} disabled={disabled} onChange={(e) => onChange(e.currentTarget.value)} aria-label={typeof label === 'string' ? label : undefined}>
        {options.map(([v, t]) => <option value={v} selected={v === value}>{t}</option>)}
      </select>
      <Icon name="down" size={15} />
    </span>
  )
  return label === undefined ? select : <label class={cls('row', disabled && 'off')}><span class="rowlabel">{label}</span>{select}</label>
}

export function TextRow({ label, value, onChange, placeholder, ltr }: { label?: string; value: string; onChange: (v: string) => void; placeholder?: string; ltr?: boolean }) {
  return (
    <label class="row">
      {label && <span class="rowlabel">{label}</span>}
      <input class={cls('field', !label && 'wide')} dir={ltr ? 'ltr' : 'auto'} value={value} placeholder={placeholder ?? label} onInput={(e) => onChange(e.currentTarget.value)} />
    </label>
  )
}

/** A number typed in its unit, kept while typing and settled when leaving the field */
export function NumberField({ value, onChange, digits = 0, min = -Infinity, max = Infinity, disabled, label }: { value: number; onChange: (v: number) => void; digits?: number; min?: number; max?: number; disabled?: boolean; label?: string }) {
  const show = (v: number) => String(+v.toFixed(digits))
  const [text, setText] = useState(show(value))
  const typing = useRef(false)
  useEffect(() => { if (!typing.current) setText(show(value)) }, [value])
  const settle = () => {
    typing.current = false
    const v = parseNumber(text)
    if (v === null) setText(show(value))
    else {
      const fixed = Math.min(max, Math.max(min, v))
      setText(show(fixed))
      if (Math.abs(fixed - value) > 1e-9) onChange(fixed)
    }
  }
  return (
    <input class="field num" inputMode="decimal" dir="ltr" value={text} disabled={disabled} aria-label={label}
      onFocus={(e) => { typing.current = true; e.currentTarget.select() }}
      onInput={(e) => setText(e.currentTarget.value)}
      onBlur={settle}
      onKeyDown={(e) => { if (e.key === 'Enter') e.currentTarget.blur() }} />
  )
}

/** A length in metres edited in millimetres */
export function MmRow({ label, value, onChange, disabled, min = 0 }: { label: string; value: number; onChange: (v: number) => void; disabled?: boolean; min?: number }) {
  return (
    <div class={cls('row', disabled && 'off')}>
      <span class="rowlabel">{label}</span>
      <NumberField label={label} value={Math.round(value * 1000)} min={min} onChange={(v) => onChange(v / 1000)} disabled={disabled} />
      <span class="unit">{unit.mm}</span>
    </div>
  )
}

/** A length in metres edited in centimetres: − and +, or typed */
export function CmRow({ label, value, onChange, min, max, step = 0.05, disabled }: { label: string; value: number; onChange: (v: number) => void; min: number; max: number; step?: number; disabled?: boolean }) {
  const set = (v: number) => onChange(Math.min(max, Math.max(min, Math.round(v * 1000) / 1000)))
  return (
    <div class={cls('row', disabled && 'off')}>
      <span class="rowlabel">{label}</span>
      <span class="stepper" dir="ltr">
        <RepeatButton icon="minus" label="−" onPress={() => set(value - step)} disabled={disabled} />
        <NumberField label={label} value={+cm(value)} digits={1} min={min * 100} max={max * 100} onChange={(v) => set(v / 100)} disabled={disabled} />
        <span class="unit">{unit.cm}</span>
        <RepeatButton icon="plus" label="+" onPress={() => set(value + step)} disabled={disabled} />
      </span>
    </div>
  )
}

export function StepRow({ label, value, text, onChange, min, max, step = 1 }: { label: string; value: number; text?: string; onChange: (v: number) => void; min: number; max: number; step?: number }) {
  const set = (v: number) => onChange(Math.min(max, Math.max(min, +v.toFixed(3))))
  return (
    <div class="row">
      <span class="rowlabel">{label}</span>
      <span class="stepper" dir="ltr">
        <RepeatButton icon="minus" label="−" onPress={() => set(value - step)} disabled={value <= min} />
        <b class="stepvalue" dir="auto">{text ?? value}</b>
        <RepeatButton icon="plus" label="+" onPress={() => set(value + step)} disabled={value >= max} />
      </span>
    </div>
  )
}

/** A button that repeats while held */
export function RepeatButton({ icon, label, onPress, disabled, class: c }: { icon?: string; label: string; onPress: () => void; disabled?: boolean; class?: string }) {
  const press = useRef(onPress)
  press.current = onPress
  const timer = useRef(0)
  const stop = () => clearTimeout(timer.current)
  useEffect(() => stop, [])
  const start = (e: TargetedPointerEvent<HTMLButtonElement>) => {
    if (e.button !== 0) return
    e.preventDefault()
    press.current()
    const again = () => {
      press.current()
      timer.current = window.setTimeout(again, 110)
    }
    timer.current = window.setTimeout(again, 450)
  }
  return (
    <button class={cls('rep', c)} dir="ltr" aria-label={label} disabled={disabled} onPointerDown={start} onPointerUp={stop} onPointerLeave={stop} onPointerCancel={stop}
      onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); press.current() } }}>
      {icon ? <Icon name={icon} size={17} stroke={2.6} /> : label}
    </button>
  )
}

export function Empty({ icon, title, text }: { icon: string; title: string; text?: string }) {
  return <div class="empty"><Icon name={icon} size={42} stroke={1.5} /><b>{title}</b>{text && <p>{text}</p>}</div>
}

export function Badge({ children, color = 'var(--tint)' }: { children: ComponentChildren; color?: string }) {
  return <span class="badge" style={{ color, background: `color-mix(in srgb, ${color} 14%, transparent)` }}>{children}</span>
}

// MARK: - Overlays: sheets, questions, menus, messages

interface Overlay { id: number; render: (close: () => void) => ComponentChildren; onClose?: () => void }
const overlays = signal<Overlay[]>([])
const toasts = signal<{ id: number; text: string; error: boolean }[]>([])
const busyText = signal<string | null>(null)
let nextId = 1

function push(render: Overlay['render'], onClose?: () => void): () => void {
  const id = nextId++
  overlays.value = [...overlays.value, { id, render, onClose }]
  return () => {
    const it = overlays.value.find((o) => o.id === id)
    if (!it) return
    overlays.value = overlays.value.filter((o) => o.id !== id)
    it.onClose?.()
  }
}

/** Opens a sheet; the content draws itself with <Sheet> */
export const openSheet = push
export function closeOverlays() {
  const open = overlays.value
  overlays.value = []
  for (const o of open) o.onClose?.()
}

/** A choice remembered in this browser */
type Wide<T> = T extends boolean ? boolean : T extends number ? number : T
export function usePref<T extends string | number | boolean>(key: string, initial: T): [Wide<T>, (v: Wide<T>) => void] {
  const [value, set] = useState<Wide<T>>(() => {
    const s = localStorage.getItem(key)
    if (s === null) return initial as Wide<T>
    return (typeof initial === 'boolean' ? s === 'true' : typeof initial === 'number' ? Number(s) : s) as Wide<T>
  })
  return [value, (v) => { localStorage.setItem(key, String(v)); set(v) }]
}

/** Is the window wide enough for a side panel? */
export function useWide(): boolean {
  const [query] = useState(() => matchMedia('(min-width: 900px)'))
  const [wide, set] = useState(query.matches)
  useEffect(() => {
    const on = () => set(query.matches)
    query.addEventListener('change', on)
    return () => query.removeEventListener('change', on)
  }, [])
  return wide
}

export function Sheet({ title, close, left, right, wide, tall, children }: { title: ComponentChildren; close: () => void; left?: ComponentChildren; right?: ComponentChildren; wide?: boolean; tall?: boolean; children?: ComponentChildren }) {
  return (
    <div class="backdrop" onPointerDown={(e) => { if (e.target === e.currentTarget) close() }}>
      <div class={cls('sheet', wide && 'wide', tall && 'tall')} role="dialog" aria-modal="true">
        <header>
          <div class="side">{left ?? <button class="textbtn" onClick={close}>{tr('Close', 'إغلاق')}</button>}</div>
          <h1>{title}</h1>
          <div class="side end">{right}</div>
        </header>
        <div class="sheetbody">{children}</div>
      </div>
    </div>
  )
}

export interface Choice { label: string; danger?: boolean; cancel?: boolean }
/** A question with buttons; gives the index of the one pressed (-1: cancelled) */
export function ask(title: string, message: string, choices: Choice[]): Promise<number> {
  return new Promise((resolve) => {
    let answer = -1
    const close = push((c) => (
      <div class="backdrop center" onPointerDown={(e) => { if (e.target === e.currentTarget) c() }}>
        <div class="alert" role="alertdialog">
          <b>{title}</b>
          {message && <p>{message}</p>}
          <div class="alertbuttons">
            {choices.map((ch, i) => <button class={cls(ch.danger && 'danger', ch.cancel && 'cancel')} onClick={() => { answer = ch.cancel ? -1 : i; close() }}>{ch.label}</button>)}
          </div>
        </div>
      </div>
    ), () => resolve(answer))
  })
}
const cancel = (): Choice => ({ label: tr('Cancel', 'إلغاء'), cancel: true })
export const confirmDelete = (title: string, message = '', label = tr('Delete', 'حذف')) => ask(title, message, [{ label, danger: true }, cancel()]).then((i) => i === 0)
export const message = (title: string, text: string) => ask(title, text, [{ label: tr('OK', 'حسنًا'), cancel: true }])

export function askText(title: string, value: string, label: string, save = tr('Save', 'حفظ')): Promise<string | null> {
  return new Promise((resolve) => {
    let out: string | null = null
    push((close) => <TextSheet title={title} value={value} label={label} save={save} done={(v) => { out = v; close() }} close={close} />, () => resolve(out))
  })
}
function TextSheet({ title, value, label, save, done, close }: { title: string; value: string; label: string; save: string; done: (v: string) => void; close: () => void }) {
  const [text, setText] = useState(value)
  const ok = text.trim().length > 0
  return (
    <div class="backdrop center" onPointerDown={(e) => { if (e.target === e.currentTarget) close() }}>
      <form class="alert" onSubmit={(e) => { e.preventDefault(); if (ok) done(text.trim()) }}>
        <b>{title}</b>
        <input class="field wide boxed" dir="auto" autofocus ref={(el) => { if (el && document.activeElement !== el && !el.dataset.f) { el.dataset.f = '1'; el.focus(); el.select() } }} value={text} placeholder={label} onInput={(e) => setText(e.currentTarget.value)} />
        <div class="alertbuttons">
          <button type="submit" disabled={!ok}>{save}</button>
          <button type="button" class="cancel" onClick={close}>{tr('Cancel', 'إلغاء')}</button>
        </div>
      </form>
    </div>
  )
}

export interface MenuItem { label: string; icon?: string; danger?: boolean; disabled?: boolean; selected?: boolean; action: () => void }
export function openMenu(e: MouseEvent, items: (MenuItem | null | false | undefined)[]) {
  const list = items.filter(Boolean) as MenuItem[]
  const r = (e.currentTarget as HTMLElement | null)?.getBoundingClientRect?.() ?? new DOMRect(e.clientX, e.clientY, 0, 0)
  const below = window.innerHeight - r.bottom > Math.min(320, list.length * 46 + 20)
  const toStart = r.left + r.width / 2 < window.innerWidth / 2
  const style: CSSProperties = {
    [below ? 'top' : 'bottom']: `${below ? r.bottom + 6 : window.innerHeight - r.top + 6}px`,
    [toStart ? 'left' : 'right']: `${Math.max(8, toStart ? r.left : window.innerWidth - r.right)}px`,
  }
  push((close) => (
    <div class="menuback" onPointerDown={(ev) => { if (ev.target === ev.currentTarget) close() }}>
      <div class="menu" style={style} role="menu">
        {list.map((i) => (
          <button role="menuitem" class={cls(i.danger && 'danger')} disabled={i.disabled} onClick={() => { close(); i.action() }}>
            <span>{i.label}</span>{i.selected ? <Icon name="check" size={18} /> : i.icon ? <Icon name={i.icon} size={18} /> : null}
          </button>
        ))}
      </div>
    </div>
  ))
}

export function toast(text: string, error = false) {
  const id = nextId++
  toasts.value = [...toasts.value.slice(-2), { id, text, error }]
  setTimeout(() => { toasts.value = toasts.value.filter((t) => t.id !== id) }, error ? 5000 : 3000)
}

/** Runs something, showing what went wrong as a message; null when it did */
export function attempt<T>(work: () => T): T | null {
  try {
    return work()
  } catch (e) {
    console.warn(e)
    toast(errorText(e), true)
    return null
  }
}
export const errorText = (e: unknown) => (e instanceof Error ? e.message : String(e))

/** Shows a working message while something long runs */
export async function busy<T>(text: string, work: () => Promise<T> | T): Promise<T | null> {
  busyText.value = text
  await new Promise((r) => setTimeout(r, 30))
  try {
    return await work()
  } catch (e) {
    console.warn(e)
    toast(errorText(e), true)
    return null
  } finally {
    busyText.value = null
  }
}

export function Overlays() {
  useEffect(() => {
    const key = (e: KeyboardEvent) => {
      const top = overlays.value.at(-1)
      if (e.key === 'Escape' && top) {
        e.stopPropagation()
        overlays.value = overlays.value.filter((o) => o.id !== top.id)
        top.onClose?.()
      }
    }
    window.addEventListener('keydown', key, true)
    return () => window.removeEventListener('keydown', key, true)
  }, [])
  return (
    <>
      {overlays.value.map((o) => <OverlayView key={o.id} o={o} />)}
      {busyText.value !== null && <div class="backdrop center top"><div class="busy"><span class="spinner" />{busyText.value}</div></div>}
      <div class="toasts" aria-live="polite">
        {toasts.value.map((t) => <div key={t.id} class={cls('toast', t.error && 'error')}><Icon name={t.error ? 'warning' : 'ok'} size={18} />{t.text}</div>)}
      </div>
    </>
  )
}
function OverlayView({ o }: { o: Overlay }) {
  const close = () => {
    if (!overlays.value.some((x) => x.id === o.id)) return
    overlays.value = overlays.value.filter((x) => x.id !== o.id)
    o.onClose?.()
  }
  return <>{o.render(close)}</>
}

// MARK: - Files

export function pickFiles(accept: string, multiple = false): Promise<File[]> {
  return new Promise((resolve) => {
    const input = document.createElement('input')
    input.type = 'file'
    input.accept = accept
    input.multiple = multiple
    input.onchange = () => resolve([...(input.files ?? [])])
    input.oncancel = () => resolve([])
    input.click()
  })
}

export function saveFile(data: Uint8Array | string | Blob, name: string, type = 'application/octet-stream') {
  const blob = data instanceof Blob ? data : new Blob([data as BlobPart], { type })
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob)
  a.download = name
  document.body.append(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(a.href), 60000)
}
