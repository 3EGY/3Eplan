// The drawing in 3D (as Drawing3DScreen in the app): each layer says what it is, with its sizes and colour
import { useEffect, useRef, useState } from 'preact/hooks'
import type { DrawingDoc, Layer3D, Look, Role } from './cad'
import { hexOf, lookColor, rgbOf, roleIcon, shownOpacity, stampFor, standard3D } from './cad'
import { call, callBytes, callWithBytes, catalog } from './core'
import { tr } from './i18n'
import { FillRow, TransparencyRow } from './inspectors'
import type { Stair } from './model'
import { changeStair, stairDetail, StairPanel, stairTitle } from './stairs'
import { backIcon, busy, errorText, forwardIcon, Icon, IconButton, NavBar, NumberField, openMenu, RepeatButton, saveFile, Section, Select, toast, Toggle } from './ui'
import { modelViewer, usdz } from './view3d'

export function Drawing3D({ doc, close }: { doc: DrawingDoc; close: () => void }) {
  const rev = doc.rev.value
  const canvas = useRef<HTMLCanvasElement>(null)
  const viewer = useRef<ReturnType<typeof modelViewer> | null>(null)
  const [chosen, setChosen] = useState<string | null>(null)
  const [stairId, setStairId] = useState<string | null>(null)
  const [building, setBuilding] = useState(true)
  const used = new Set(doc.d.entities.filter((e) => e.kind !== 'text').map((e) => e.layer))
  const looks = doc.open.looks.filter((l) => used.has(l.id))

  useEffect(() => {
    const v = (viewer.current = modelViewer(canvas.current!))
    v.onTap = (name, info) => {
      if (info?.type === 'stairs' && info.id) return setStairId(info.id)
      if (name && doc.d.layers.some((l) => l.id === name)) {
        setStairId(null)
        setChosen(name)
      }
    }
    return () => v.dispose()
  }, [])

  const first = useRef(true)
  useEffect(() => {
    setBuilding(true)
    const t = setTimeout(() => {
      try {
        viewer.current?.show(callBytes('drawing.model'))
      } catch (e) {
        toast(errorText(e), true)
      }
      setBuilding(false)
    }, first.current ? 40 : 250)
    first.current = false
    return () => clearTimeout(t)
  }, [rev])

  const setLook = (id: string, settings: Layer3D) => {
    // The look shown becomes the drawing's own, as the app saves it
    doc.set({ ...doc.d, layers3D: { ...doc.d.layers3D, [id]: settings } })
  }

  const look = looks.find((l) => l.id === chosen)
  const { stairs, metresPerUnit: k, walls } = doc.stairs()
  // A stair's lengths are metres in its panel and drawing units in the drawing
  const stair = stairs.find((x) => x.id === stairId)
  const setStairs = (list: Stair[]) => doc.set({ ...doc.d, stairs: list }, true)
  const editStair = (x: Stair) => {
    const back = changeStair(x, 'unscale', k)
    setStairs(stairs.map((y) => (y.id === back.id ? back : y)))
  }
  return (
    <div class="page">
      <NavBar title={tr('Drawing in 3D', 'المخطط ثلاثي الأبعاد')} left={<button class="textbtn bold" onClick={() => { void doc.saveNow(); close() }}>{tr('Done', 'تم')}</button>}
        right={<>
          <IconButton icon="fit" label={tr('Show all', 'عرض الكل')} onClick={() => viewer.current?.frame()} />
          <IconButton icon="share" label={tr('Export the 3D model', 'تصدير المجسم')} onClick={(e) => openMenu(e, [
            { label: 'GLB', icon: 'cube', action: () => void exportModel(doc, 'glb') },
            { label: 'OBJ (ZIP)', icon: 'cube', action: () => void exportModel(doc, 'obj') },
            { label: 'USDZ', icon: 'cube', action: () => void exportModel(doc, 'usdz') },
          ])} />
        </>} />
      <div class="work split">
        <div class="main">
          {doc.d.metresPerUnit === undefined && <div class="hintbar warn">{tr('The scale is not set, so the sizes are guessed. Set it with “Scale” for true sizes.', 'المقياس غير محدد، فالأبعاد تقديرية. حدِّده من «المقياس» لتظهر الأبعاد الحقيقية.')}</div>}
          <div class="stage model">
            <canvas ref={canvas} />
            {building && <div class="floating tl"><span class="btn small"><span class="spinner" />{tr('Building…', 'جاري البناء…')}</span></div>}
          </div>
        </div>
        <div class="dock">
          {stair ? (
            <StairPanel key={stair.id} stair={changeStair(stair, 'scale', k)} onChange={editStair} close={() => setStairId(null)}
              onDelete={() => { setStairs(stairs.filter((x) => x.id !== stair.id)); setStairId(null) }} />
          ) : look ? <LayerForm look={look} walls={walls.filter((w) => w !== look.id)} set={(s) => setLook(look.id, s)} back={() => setChosen(null)} /> : (
            <>
              <div class="note">{tr('Choose what each layer is. Tap a layer, or a part of the model, for its height, thickness and colour.', 'حدّد ماذا تمثل كل طبقة. اضغط الطبقة أو جزءًا من المجسم لضبط ارتفاعها وسماكتها ولونها.')}</div>
              <div class="roomlist">
                {looks.map((l) => {
                  const shown = doc.d.layers.find((x) => x.id === l.id)?.visible
                  return (
                    <button class="row" key={l.id} style={shown ? undefined : { opacity: 0.5 }} onClick={() => setChosen(l.id)}>
                      <span class="swatch" style={{ background: lookColor(l) }} />
                      <span class="rowlabel"><bdi>{l.id}</bdi><small>{roleTitle(l.settings.role)}{shown ? '' : ' · ' + tr('Hidden in the drawing', 'مخفية في المخطط')}</small></span>
                      <span class="chev"><Icon name={forwardIcon} size={17} /></span>
                    </button>
                  )
                })}
              </div>
              <div class="layersection">{tr('Stairs', 'الدرج')}</div>
              {stairs.length > 0 ? (
                <div class="roomlist">{stairs.map((x) => (
                  <button class="row" key={x.id} onClick={() => setStairId(x.id)}>
                    <span class="rowicon"><Icon name="stairs" size={18} /></span>
                    <span class="rowlabel">{stairTitle(x)}<small>{stairDetail(x)}</small></span>
                    <span class="chev"><Icon name={forwardIcon} size={17} /></span>
                  </button>
                ))}</div>
              ) : <span class="note">{tr('No stairs were recognised. In “Edit”, select the lines of a stair and choose “Stairs”, or set its layer to “Stairs” here.', 'لم يتم التعرف على درج. في «تحرير» حدّد خطوط الدرج واختر «درج»، أو اجعل طبقته هنا «درج».')}</span>}
              {doc.d.stairs && <button class="btn small" onClick={() => { const { stairs: _, ...rest } = doc.d; doc.set(rest, true); setStairId(null) }}><Icon name="find" size={17} />{tr('Recognise the stairs again', 'التعرف على الدرج من جديد')}</button>}
              <button class="btn small" onClick={() => { const { layers3D: _, ...rest } = doc.d; doc.set(rest) }}><Icon name="wand" size={17} />{tr('Guess again from the layer names', 'خمّن من جديد من أسماء الطبقات')}</button>
            </>
          )}
        </div>
      </div>
    </div>
  )
}

const roleTitle = (r: Role) => catalog.layer3DRoles.find((x) => x.id === r)?.title ?? r
const extruded = (r: Role) => ['walls', 'columns', 'doors', 'windows', 'furniture'].includes(r)

function Metres({ label, value, set, step, min, max }: { label: string; value: number; set: (v: number) => void; step: number; min: number; max: number }) {
  const put = (v: number) => set(Math.min(max, Math.max(min, Math.round(v * 1000) / 1000)))
  return (
    <div class="row">
      <span class="rowlabel">{label}</span>
      <span class="stepper" dir="ltr">
        <RepeatButton icon="minus" label="−" onPress={() => put(value - step)} />
        <NumberField label={label} value={value} digits={3} min={min} max={max} onChange={put} />
        <span class="unit">{tr('m', 'م')}</span>
        <RepeatButton icon="plus" label="+" onPress={() => put(value + step)} />
      </span>
    </div>
  )
}

function LayerForm({ look, walls, set, back }: { look: Look; walls: string[]; set: (s: Layer3D) => void; back: () => void }) {
  const s = look.settings
  const change = (part: Partial<Layer3D>) => set({ ...s, ...part })
  return (
    <>
      <div class="head">
        <IconButton icon={backIcon} label={tr('All layers', 'كل الطبقات')} onClick={back} />
        <div class="t"><b><bdi>{look.id}</bdi></b><small>{roleTitle(s.role)}</small></div>
        <span style={{ color: lookColor(look) }}><Icon name={roleIcon[s.role]} /></span>
      </div>
      <Section>
        <Select label={tr('This layer is', 'هذه الطبقة')} value={s.role} options={catalog.layer3DRoles.map((r) => [r.id, r.title])} onChange={(r) => set({ ...standard3D(r as Role), color: s.color, opacity: s.opacity })} />
        {extruded(s.role) && <>
          <Metres label={tr('Height', 'الارتفاع')} value={s.height} set={(height) => change({ height })} step={0.1} min={0.01} max={100} />
          <Metres label={s.role === 'windows' ? tr('Sill height', 'ارتفاع الجلسة') : tr('Starts at', 'يبدأ من ارتفاع')} value={s.base} set={(base) => change({ base })} step={0.1} min={-50} max={100} />
          <Metres label={tr('Thickness of each line', 'سماكة كل خط')} value={s.thickness} set={(thickness) => change({ thickness })} step={0.01} min={0.005} max={5} />
          <Toggle label={tr('Closed shapes are solid blocks', 'الأشكال المغلقة كتل مصمتة')} value={s.solid} onChange={(solid) => change({ solid })} />
          {s.role === 'walls' && <Toggle label={tr('Fill double wall lines', 'ملء الحائط المرسوم بخطين')} value={s.pairGap > 0} onChange={(on) => change({ pairGap: on ? 0.45 : 0 })} />}
          {s.role === 'walls' && s.pairGap > 0 && <Metres label={tr('Thickest wall', 'أقصى سماكة للحائط')} value={s.pairGap} set={(pairGap) => change({ pairGap })} step={0.05} min={0.05} max={2} />}
        </>}
        {s.role === 'slab' && <>
          <Metres label={tr('Level of the top', 'منسوب السطح العلوي')} value={s.base} set={(base) => change({ base })} step={0.1} min={-50} max={100} />
          <Metres label={tr('Thickness', 'السماكة')} value={s.thickness} set={(thickness) => change({ thickness })} step={0.01} min={0.01} max={5} />
        </>}
        {s.role === 'lines' && <>
          <Metres label={tr('Line width', 'عرض الخط')} value={s.thickness} set={(thickness) => change({ thickness })} step={0.01} min={0.002} max={1} />
          <Metres label={tr('Level', 'المنسوب')} value={s.base} set={(base) => change({ base })} step={0.1} min={-50} max={100} />
        </>}
        {s.role !== 'hidden' && <TransparencyRow value={shownOpacity(s)} onChange={(opacity) => change({ opacity })} />}
        {s.role !== 'hidden' && (
          <div class="row">
            <span class="rowlabel">{tr('Colour', 'اللون')}</span>
            {s.color && <button class="textbtn" onClick={() => change({ color: undefined })}>{tr('Usual colour', 'اللون المعتاد')}</button>}
            <input type="color" value={s.color ? hexOf(s.color) : lookColor(look)} aria-label={tr('Colour', 'اللون')} onChange={(e) => change({ color: rgbOf(e.currentTarget.value) })} />
          </div>
        )}
      </Section>
      {s.role === 'windows' && (
        <Section title={tr('Masonry over and under', 'المباني فوق الشباك وتحته')} footer={tr('“Like the wall” takes the height, thickness and colour of the nearest wall, or of the layer you choose.', '«مثل الحائط» يأخذ ارتفاع وسُمك ولون أقرب حائط، أو الطبقة التي تختارها.')}>
          {(['above', 'below'] as const).map((side) => {
            const key = side === 'above' ? 'aboveLayer' : 'belowLayer'
            return (
              <div key={side}>
                <FillRow label={side === 'above' ? tr('Above', 'فوق الشباك') : tr('Below', 'تحت الشباك')} value={s[side] ?? 'wall'} onChange={(v) => change({ [side]: v })} />
                {(s[side] ?? 'wall') === 'wall' && walls.length > 0 && (
                  <Select label={tr('Like the wall', 'مثل الحائط')} value={s[key] ?? ''} options={[['', tr('Automatic', 'تلقائي')], ...walls.map((w): [string, string] => [w, w])]} onChange={(w) => change({ [key]: w || undefined })} />
                )}
              </div>
            )
          })}
        </Section>
      )}
      <p class="note">{s.role === 'walls'
        ? tr('Walls drawn as two parallel lines become one solid wall between them. A wall drawn as one line in its middle takes the thickness above.', 'الحائط المرسوم بخطين متوازيين يصبح حائطًا مصمتًا بينهما. الحائط المرسوم بخط واحد في منتصفه يأخذ السماكة أعلاه.')
        : s.role === 'slab' ? tr('Closed shapes and circles on this layer become floors, slabs or roofs.', 'الأشكال المغلقة والدوائر في هذه الطبقة تصبح أرضيات أو بلاطات أو أسقفًا.')
          : s.role === 'stairs' ? tr('The lines of this layer are the steps of stairs; each stair found is in the list of stairs.', 'خطوط هذه الطبقة هي درجات السلم؛ كل درج تم التعرف عليه يظهر في قائمة الدرج.')
          : extruded(s.role) ? tr('Lines become thin walls of this thickness; closed shapes and circles become blocks when “solid” is on.', 'الخطوط تصبح ألواحًا بهذه السماكة، والأشكال المغلقة والدوائر تصبح كتلًا عند تفعيل «مصمتة».') : ''}</p>
      <button class="btn small" onClick={() => set(standard3D(s.role))}><Icon name="undo" size={17} />{tr('Usual sizes', 'الأبعاد المعتادة')}</button>
    </>
  )
}

const exportModel = (doc: DrawingDoc, format: 'glb' | 'obj' | 'usdz') => busy(tr('Exporting…', 'جاري التصدير…'), async () => {
  const base = `${stampFor(doc.d).fileBase}_3D`
  call('drawing.open', { drawing: doc.d })
  if (format === 'glb') saveFile(callBytes('drawing.model'), `${base}.glb`, 'model/gltf-binary')
  else if (format === 'usdz') saveFile(await usdz(callBytes('drawing.model')), `${base}.usdz`, 'model/vnd.usdz+zip')
  else {
    const m = call<{ obj: string; mtl: string }>(`drawing.obj:${base}.mtl`), bytes = (s: string) => new TextEncoder().encode(s)
    call('files.clear')
    callWithBytes(`files.add:${base}.obj`, bytes(m.obj))
    callWithBytes(`files.add:${base}.mtl`, bytes(m.mtl))
    saveFile(callBytes('files.zip'), `${base}_OBJ.zip`, 'application/zip')
  }
  toast(tr('Saved to your downloads', 'تم الحفظ في التنزيلات'))
})
