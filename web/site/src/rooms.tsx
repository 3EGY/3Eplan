// Adding rooms by their sizes (instead of scanning them)
import { useState } from 'preact/hooks'
import { L, roomPresets, tr } from './i18n'
import { scanMessage } from './home'
import type { Room } from './model'
import { session, settings } from './state'
import { attempt, Icon, MmRow, Section, Segmented, Select, Sheet, TextRow, toast } from './ui'

const categories: Record<string, string> = {
  'Living room': 'livingRoom', 'Dining room': 'diningRoom', 'Master bedroom': 'bedroom', Bedroom: 'bedroom', 'Kids’ room': 'bedroom',
  Kitchen: 'kitchen', Bathroom: 'bathroom', 'Master bath': 'bathroom',
}

export function RoomSheet({ first, project, close }: { first?: boolean; project?: string; close: () => void }) {
  const rooms = (session.value?.project.id === project || !project ? session.value?.plan.rooms : undefined) ?? []
  const presets = roomPresets()
  const [name, setName] = useState(presets[Math.min(rooms.length, 3)])
  const [width, setWidth] = useState(4)
  const [depth, setDepth] = useState(3.5)
  const [height, setHeight] = useState(settings.value.building.wallHeight)
  const [beside, setBeside] = useState(rooms[rooms.length - 1]?.id ?? '')
  const [side, setSide] = useState('right')
  const [shift, setShift] = useState(0)

  const save = () => {
    const s = session.value
    if (!s) return
    const key = Object.keys(categories).find((k) => L(k) === name.trim())
    const ok = attempt(() => {
      s.call('room.add', {
        name: name.trim(), category: key ? categories[key] : 'unidentified', width, depth, height,
        thickness: settings.value.building.wallThickness, ...(beside ? { beside, side, shift } : {}),
      })
      return true
    })
    if (ok) {
      toast(tr('Room added', 'تمت إضافة الغرفة'))
      close()
    }
  }

  return (
    <Sheet title={first ? tr('First room', 'الغرفة الأولى') : tr('Add a room', 'إضافة غرفة')} close={close}
      left={<button class="textbtn" onClick={close}>{L('Cancel')}</button>}
      right={<button class="textbtn bold" disabled={!name.trim()} onClick={save}>{tr('Add', 'إضافة')}</button>}>
      <Section title={L('Room name')}>
        <TextRow value={name} onChange={setName} placeholder={L('Room name')} />
        <div class="pad chips">{presets.map((p) => <button class={p === name ? 'chip small on' : 'chip small'} onClick={() => setName(p)}>{p}</button>)}</div>
      </Section>
      <Section title={L('Dimensions')} footer={tr('Inside, between the wall faces.', 'من الداخل، بين أوجه الحوائط.')}>
        <MmRow label={tr('Width (across)', 'العرض (أفقي)')} value={width} min={300} onChange={setWidth} />
        <MmRow label={tr('Length (up)', 'الطول (رأسي)')} value={depth} min={300} onChange={setDepth} />
        <MmRow label={tr('Ceiling height', 'ارتفاع السقف')} value={height} min={1500} onChange={setHeight} />
      </Section>
      {rooms.length > 0 && (
        <Section title={tr('Where', 'المكان')} footer={tr('The distance moves it along that side, to line it up.', 'المسافة تحرّكها على هذه الجهة لضبط المحاذاة.')}>
          <Select label={tr('Next to', 'بجوار')} value={beside} options={rooms.map((r: Room) => [r.id, r.name])} onChange={setBeside} />
          <div class="pad"><Segmented ltr value={side} onChange={setSide} options={[['left', tr('Left', 'يسار')], ['up', tr('Top', 'أعلى')], ['down', tr('Bottom', 'أسفل')], ['right', tr('Right', 'يمين')]]} /></div>
          <MmRow label={tr('Distance along it', 'الإزاحة على الجهة')} value={shift} min={-60000} onChange={setShift} />
        </Section>
      )}
      <button class="btn fill" onClick={() => void scanMessage()}><Icon name="scan" size={18} />{tr('Or scan it with the camera', 'أو امسحها بالكاميرا')}</button>
    </Sheet>
  )
}
