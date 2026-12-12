import { L, tr } from './i18n'
import { Icon, Sheet } from './ui'

export function Onboarding({ close }: { close: () => void }) {
  const steps: [string, string, string][] = [
    ['scan', tr('Bring your scan', 'أحضر المسح'), tr('Scan the place with the phone app, share the project file (.3EQTO), and open it here. You can also draw rooms by their sizes.', 'امسح المكان بتطبيق الهاتف ثم شارك ملف المشروع (‎.3EQTO) وافتحه هنا، أو ارسم الغرف بمقاساتها.')],
    ['ruler', L('Model and dimensions, labeled'), L('Wall lengths, ceiling heights and door and window sizes are labeled. Measure, add notes and photos, and enter tape-measured values.')],
    ['zap', tr('Design every trade', 'صمّم كل التخصصات'), tr('Electrical, plumbing, finishes, carpentry and furniture: place elements on the plan or on a wall, and lay the runs automatically.', 'كهرباء وسباكة وتشطيبات ونجارة وفرش: ضع العناصر على المخطط أو على الحائط، ومدّد الخطوط تلقائيًا.')],
    ['share', tr('Export', 'التصدير'), tr('Layered PDF and DXF, Excel quantities, 3D model, and the project file that the phone app opens.', 'ملفات PDF و DXF بالطبقات، وحصر Excel، ونموذج ثلاثي الأبعاد، وملف المشروع الذي يفتحه تطبيق الهاتف.')],
  ]
  return (
    <Sheet title={L('How to use')} close={close} left={<span />} right={<button class="textbtn bold" onClick={close}>{L('Done')}</button>}>
      <div class="steps">
        {steps.map(([icon, title, text]) => <div><Icon name={icon} size={30} stroke={1.7} /><div><b>{title}</b><p>{text}</p></div></div>)}
      </div>
      <button class="btn primary fill" onClick={close}>{L('Get started')}</button>
    </Sheet>
  )
}
