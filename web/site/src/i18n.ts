import ar from './generated/strings.ar.json'
import en from './generated/strings.en.json'
import { version } from './generated/version.json'

export const appVersion: string = version
export const lang: 'ar' | 'en' = document.documentElement.lang === 'ar' ? 'ar' : 'en'
export const isArabic = lang === 'ar'
const table = (isArabic ? ar : en) as Record<string, string>
export const strings = table

/** Text written in both languages where it is used, as in the app */
export const tr = (english: string, arabic: string): string => (isArabic ? arabic : english)

/** A text of the app's own translations; %@ and %lld are filled in order */
export function L(key: string, ...args: (string | number)[]): string {
  let i = 0
  return (table[key] ?? key).replace(/%(\d+\$)?(@|lld)/g, (_, pos) => String(args[pos ? parseInt(pos) - 1 : i++] ?? ''))
}

export function setLanguage(l: 'ar' | 'en') {
  localStorage.setItem('lang', l)
  location.reload()
}

// Numbers as the app writes them
export const mm = (metres: number) => String(Math.round(metres * 1000))
export const cm = (metres: number) => {
  const v = Math.round(metres * 1000) / 10
  return Number.isInteger(v) ? String(v) : v.toFixed(1)
}
export const meters = (v: number, digits = 2) => v.toFixed(digits)
export const area = (v: number) => v.toFixed(1)
export const unit = { mm: tr('mm', 'مم'), cm: tr('cm', 'سم'), m: tr('m', 'م'), m2: tr('m²', 'م²') }

/** Typed numbers, Arabic digits included */
export function parseNumber(text: string): number | null {
  const s = text
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x6f0))
    .replace(/٫|,/g, '.')
    .trim()
  const v = parseFloat(s)
  return Number.isFinite(v) ? v : null
}

export const dateText = (iso: string) =>
  new Date(iso).toLocaleDateString(isArabic ? 'ar-EG-u-nu-latn' : 'en-GB', { day: 'numeric', month: 'short', year: 'numeric' })
export const dateTimeText = (iso: string) =>
  new Date(iso).toLocaleString(isArabic ? 'ar-EG-u-nu-latn' : 'en-GB', { dateStyle: 'medium', timeStyle: 'short' })

export const roomPresets = (): string[] =>
  ['Living room', 'Dining room', 'Master bedroom', 'Bedroom', 'Kids’ room', 'Study', 'Kitchen', 'Bathroom', 'Master bath', 'Balcony', 'Entrance', 'Hallway', 'Storage'].map((k) => L(k))

const styleKeys: Record<string, string> = {
  swingDoor: 'Swing door',
  slidingDoor: 'Sliding door',
  foldingDoor: 'Folding door',
  casementWindow: 'Casement window',
  slidingWindow: 'Sliding window',
  fixedWindow: 'Fixed window',
  awningWindow: 'Awning window',
}
export const styleTitle = (s: string): string => L(styleKeys[s] ?? s)
export const styleKinds: Record<string, string[]> = {
  door: ['swingDoor', 'slidingDoor', 'foldingDoor'],
  window: ['casementWindow', 'slidingWindow', 'fixedWindow', 'awningWindow'],
  opening: [],
}
export const columnTitle = (c: { width: number; depth: number }) => L('Column %@×%@', mm(c.width), mm(c.depth))
export const openingTitle = (o: { kind: string; style?: string }): string =>
  o.style ? styleTitle(o.style) : o.kind === 'door' ? L('Door') : o.kind === 'window' ? L('Window') : L('Opening')
