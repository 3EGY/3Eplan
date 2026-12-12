// Photos of the site and of notes
import { useEffect, useState } from 'preact/hooks'
import { L, mm, tr } from './i18n'
import type { SitePhoto } from './model'
import { uuid } from './model'
import type { Session } from './state'
import * as store from './store'
import { confirmDelete, Empty, Icon, openSheet, Sheet } from './ui'

/** A picture kept with the project */
export function StoredImage({ project, path, onClick }: { project: string; path: string; onClick?: () => void }) {
  const [url, setUrl] = useState<string | null>(null)
  const [missing, setMissing] = useState(false)
  useEffect(() => {
    let made: string | null = null, alive = true
    void store.getFile(project, path).then((blob) => {
      if (!alive) return
      if (!blob) return setMissing(true)
      made = URL.createObjectURL(blob)
      setUrl(made)
    })
    return () => {
      alive = false
      if (made) URL.revokeObjectURL(made)
    }
  }, [project, path])
  if (missing) return <div class="empty" style={{ padding: '10px' }}><Icon name="image" size={22} /></div>
  return url ? <img src={url} alt="" loading="lazy" onClick={onClick} style={onClick ? { cursor: 'pointer' } : undefined} onError={() => setMissing(true)} /> : null
}

/** The picture filling the window */
export const showPhoto = (project: string, path: string) => openSheet((close) => (
  <div class="lightbox" onClick={close}>
    <StoredImage project={project} path={path} />
    <button class="iconbtn x" aria-label={L('Close')} onClick={close}><Icon name="close" size={26} /></button>
  </div>
))

/** Keeps a chosen picture with the project, no larger than 2048 (as the app does); gives its path */
export async function savePhoto(project: string, file: Blob): Promise<string> {
  const path = `photos/IMG_${uuid().slice(0, 8)}.jpg`
  let blob = file
  try {
    const bitmap = await createImageBitmap(file)
    const k = Math.min(1, 2048 / Math.max(bitmap.width, bitmap.height))
    const canvas = document.createElement('canvas')
    canvas.width = Math.round(bitmap.width * k)
    canvas.height = Math.round(bitmap.height * k)
    canvas.getContext('2d')!.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
    blob = await new Promise<Blob>((resolve) => canvas.toBlob((b) => resolve(b ?? file), 'image/jpeg', 0.85))
  } catch { /* a picture this browser can't read is kept as it is */ }
  await store.putFile(project, path, blob)
  return path
}

function PhotoViewer({ session, photo, close }: { session: Session; photo: SitePhoto; close: () => void }) {
  const plan = session.plan
  const room = plan.rooms.find((r) => r.id === photo.roomId)
  const info = [room?.name, photo.wallId && L('Shows wall %@', photo.wallId), photo.isAuto ? L('Automatic') : L('Manual'), L('%@ mm above floor', mm(photo.cameraPosition.z))].filter(Boolean).join(' · ')
  const remove = async () => {
    if (!(await confirmDelete(L('Delete this photo?')))) return
    session.edit((d) => { d.plan.sitePhotos = d.plan.sitePhotos.filter((p) => p.id !== photo.id) })
    if (!session.plan.annotations.some((a) => a.photos.includes(photo.path))) await store.deleteFile(session.project.id, photo.path)
    close()
  }
  return (
    <Sheet title={photo.id} close={close} wide right={<button class="textbtn danger" onClick={() => void remove()}>{L('Delete')}</button>}>
      <div style={{ background: '#000', borderRadius: '12px', overflow: 'hidden', display: 'flex', justifyContent: 'center' }} class="onephoto"><StoredImage project={session.project.id} path={photo.path} onClick={() => showPhoto(session.project.id, photo.path)} /></div>
      <p class="secondary" style={{ padding: '12px 4px', fontSize: '14px' }}>{info}</p>
    </Sheet>
  )
}
export const openSitePhoto = (session: Session, photo: SitePhoto) => openSheet((close) => <PhotoViewer session={session} photo={photo} close={close} />)

export function PhotoGallery({ session, close }: { session: Session; close: () => void }) {
  session.rev.value
  const plan = session.plan
  const groups: [string, SitePhoto[]][] = [
    ...plan.rooms.map((r): [string, SitePhoto[]] => [r.name, plan.sitePhotos.filter((p) => p.roomId === r.id)]),
    [L('Other'), plan.sitePhotos.filter((p) => !plan.rooms.some((r) => r.id === p.roomId))],
  ]
  return (
    <Sheet title={L('Site photos %lld', plan.sitePhotos.length)} close={close} wide left={<span />} right={<button class="textbtn bold" onClick={close}>{L('Done')}</button>}>
      {plan.sitePhotos.length === 0 && <Empty icon="image" title={L('No site photos yet')} text={tr('Photos taken while scanning with the phone come with the project file.', 'الصور الملتقطة أثناء المسح بالهاتف تأتي مع ملف المشروع.')} />}
      {groups.filter((g) => g[1].length).map(([title, photos]) => (
        <section class="group">
          <h2>{title} · {photos.length}</h2>
          <div class="photos">{photos.map((p) => <div class="ph" key={p.id}><StoredImage project={session.project.id} path={p.path} onClick={() => openSitePhoto(session, p)} /></div>)}</div>
        </section>
      ))}
    </Sheet>
  )
}
