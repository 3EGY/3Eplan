// Quantities of every trade, for the whole home or one room
import { useState } from 'preact/hooks'
import { call, callBytes, catalog, tradeInfo } from './core'
import { meters, tr } from './i18n'
import { tradeIcon } from './icons'
import type { Session } from './state'
import { attempt, Badge, Empty, Icon, openSheet, saveFile, Section, Select, Sheet } from './ui'

interface Row { id: string; title: string; detail?: string; unit: string; existing?: number; proposed?: number; quantity: number }
interface Part { id: string; title: string; rows: Row[] }

const each = tr('ea', 'عدد')
const show = (v: number, unit: string) => (unit === each || unit === 'ea' || unit === 'عدد' ? String(Math.round(v)) : meters(v))
const parts = (trade: string, roomId?: string) => call<Part[]>('takeoff', { trade, ...(roomId ? { roomId } : {}) }).filter((p) => p.rows.length)

export const openTakeoff = (session: Session, trade = 'electrical') => openSheet((close) => <TakeoffSheet session={session} initial={trade} close={close} />)

export function exportExcel(session: Session) {
  attempt(() => {
    const name = call<{ fileBase: string }>('stamp').fileBase || session.project.name
    saveFile(callBytes('export.xlsx'), `${name}.xlsx`, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet')
  })
}

export function TradeBar({ value, onChange, counts }: { value: string; onChange: (t: string) => void; counts: Record<string, number> }) {
  return (
    <div class="chips">
      {catalog.trades.map((t) => (
        <button class={value === t.id ? 'tradechip on' : 'tradechip'} style={{ '--c': t.color }} onClick={() => onChange(t.id)}>
          <Icon name={tradeIcon[t.id] ?? 'box'} size={16} />{t.title}{counts[t.id] ? <i>{counts[t.id]}</i> : null}
        </button>
      ))}
    </div>
  )
}

function TakeoffSheet({ session, initial, close }: { session: Session; initial: string; close: () => void }) {
  const [trade, setTrade] = useState(initial)
  const [room, setRoom] = useState('')
  const counts = Object.fromEntries(catalog.trades.map((t) => [t.id, parts(t.id).reduce((s, p) => s + p.rows.length, 0)]))
  const sections = parts(trade, room)
  const color = tradeInfo(trade).color
  return (
    <Sheet title={tr('Quantities', 'الحصر')} close={close} wide tall right={<button class="textbtn bold" onClick={() => exportExcel(session)}>Excel</button>}>
      <div style={{ marginBottom: '12px' }}><TradeBar value={trade} onChange={setTrade} counts={counts} /></div>
      <Section><Select label={tr('Room', 'الغرفة')} value={room} options={[['', tr('Whole home', 'كل الشقة')], ...session.plan.rooms.map((r): [string, string] => [r.id, r.name])]} onChange={setRoom} /></Section>
      {sections.length === 0 && <Empty icon={tradeIcon[trade] ?? 'box'} title={tr('Nothing to count yet', 'لا توجد كميات بعد')} text={trade === 'finishes' ? tr('Choose finishes for the rooms in the trades editor.', 'اختر تشطيبات الغرف من شاشة التخصصات.') : tr('Add elements on the plan or on a wall.', 'أضف عناصر على المخطط أو على الحائط.')} />}
      {sections.map((p) => (
        <Section key={p.id} title={p.title}>
          {p.rows.map((r) => (
            <div class="qrow" key={r.id}>
              <div class="t">
                {r.title}
                {r.detail && <small>{r.detail}</small>}
                {(!!r.existing || !!r.proposed) && (
                  <div class="hrow" style={{ marginTop: '3px', gap: '6px' }}>
                    {!!r.existing && <Badge color="#1d8a3d">{tr('existing', 'قائم')} {show(r.existing, r.unit)}</Badge>}
                    {!!r.proposed && <Badge color={color}>{tr('proposed', 'مقترح')} {show(r.proposed, r.unit)}</Badge>}
                  </div>
                )}
              </div>
              <b>{show(r.quantity, r.unit)}</b><span class="unit">{r.unit}</span>
            </div>
          ))}
        </Section>
      ))}
      {sections.length > 0 && <p class="note">{tr('Quantities are calculated from the scan; check critical dimensions on site.', 'الكميات محسوبة من المسح؛ راجع المقاسات المهمة في الموقع.')}</p>}
    </Sheet>
  )
}
