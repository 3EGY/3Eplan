import './style.css'
import { render } from 'preact'
import { lazy, Suspense } from 'preact/compat'
import { useEffect, useState } from 'preact/hooks'
import { loadCore } from './core'
import { Home } from './home'
import { tr } from './i18n'
import { installDrop, openFile } from './importing'
import { Onboarding } from './onboarding'
import { ProjectScreen } from './project'
import { closeProject, go, loadAll, openProject, readRoute, route, session } from './state'
import { openStore } from './store'
import { Empty, NavBar, openSheet, Overlays } from './ui'

const TradeEditor = lazy(() => import('./trades').then((m) => ({ default: m.TradeEditor })))
const DrawingScreen = lazy(() => import('./drawings').then((m) => ({ default: m.DrawingScreen })))

export function Loading() {
  return <div class="page"><div class="boot"><span class="spinner" /></div></div>
}

function ProjectRoute({ id }: { id: string }) {
  const [missing, setMissing] = useState(false)
  useEffect(() => {
    let alive = true
    setMissing(false)
    void openProject(id).then((ok) => { if (alive && !ok) setMissing(true) })
    return () => { alive = false }
  }, [id])
  const s = session.value
  if (missing) {
    return (
      <div class="page">
        <NavBar title="3Eplan" back={() => go('/')} />
        <Empty icon="folder" title={tr('This project is not in this browser', 'هذا المشروع غير موجود في هذا المتصفح')} text={tr('Open its .3EQTO file from the home page.', 'افتح ملفه ‎.3EQTO من الصفحة الرئيسية.')} />
      </div>
    )
  }
  if (!s || s.project.id !== id) return <Loading />
  return route.value[2] === 'trades' ? <TradeEditor session={s} trade={route.value[3] ?? 'electrical'} /> : <ProjectScreen session={s} />
}

function App() {
  const r = route.value
  useEffect(() => { if (r[0] !== 'p') void closeProject() }, [r[0]])
  return (
    <>
      <Suspense fallback={<Loading />}>
        {r[0] === 'p' && r[1] ? <ProjectRoute id={r[1]} /> : r[0] === 'd' && r[1] ? <DrawingScreen id={r[1]} key={r[1]} /> : <Home />}
      </Suspense>
      <Overlays />
    </>
  )
}

async function start() {
  const root = document.getElementById('app')!
  try {
    const bar = document.createElement('div')
    bar.className = 'bar'
    const fillBar = document.createElement('i')
    fillBar.style.width = '0'
    bar.append(fillBar)
    root.querySelector('.spinner')?.replaceWith(bar)
    await Promise.all([openStore(), loadCore((f) => { fillBar.style.width = `${Math.round(f * 100)}%` })])
    await loadAll()
    readRoute()
    window.addEventListener('hashchange', readRoute)
    window.addEventListener('beforeunload', () => void session.value?.save())
    document.addEventListener('visibilitychange', () => { if (document.hidden && session.value && !session.value.saved.value) void session.value.save() })
    root.replaceChildren()
    render(<App />, root)
    installDrop(openFile)
    if (!localStorage.getItem('didShowOnboarding')) {
      localStorage.setItem('didShowOnboarding', '1')
      openSheet((close) => <Onboarding close={close} />)
    }
    void navigator.storage?.persist?.()
  } catch (e) {
    console.error(e)
    root.innerHTML = ''
    const box = document.createElement('div')
    box.className = 'boot'
    box.textContent = tr('3Eplan could not start in this browser. Update the browser and try again.', 'تعذّر تشغيل 3Eplan في هذا المتصفح. حدّث المتصفح وحاول مرة أخرى.') + ' — ' + (e instanceof Error ? e.message : String(e))
    root.append(box)
  }
}

// For trying things from the console while developing
if (import.meta.env.DEV) void Promise.all([import('./core'), import('./store'), import('./pdf'), import('./exports')]).then(([core, store, pdf, exports]) => Object.assign(window, { e3: { core, store, pdf, exports, openFile, session } }))

void start()
