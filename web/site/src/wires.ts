import type { Conductor } from './model'

/** "2×2.5 + 1×1.5 · Cat6", as on the drawings */
export function wireText(list: Conductor[]): string {
  const wires = new Map<number, number>(), cables = new Map<string, number>()
  for (const c of list) {
    if (c.role === 'data' || c.role === 'signal') cables.set(c.cable, (cables.get(c.cable) ?? 0) + 1)
    else wires.set(c.sizeMM2, (wires.get(c.sizeMM2) ?? 0) + 1)
  }
  return [
    ...[...wires].map(([size, n]) => `${n}×${size}`),
    ...[...cables].map(([name, n]) => (n > 1 ? `${n}×${name}` : name)),
  ].join(' + ')
}
