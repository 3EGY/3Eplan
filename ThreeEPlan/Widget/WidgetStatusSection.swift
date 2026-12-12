import SwiftUI
import WidgetKit

/// Settings › Home-screen widget: whether the widget came with this copy of the app, whether it can read the projects,
/// how many are on the screens, and how to add one. A sideloading tool may strip the widget out when it signs the app.
struct WidgetStatusSection: View {
    @State private var installed: Int?
    @State private var refreshed = false

    private var embedded: Bool {
        guard let plugIns = Bundle.main.builtInPlugInsURL else { return false }
        return FileManager.default.fileExists(atPath: plugIns.appendingPathComponent("ThreeEPlanWidget.appex").path)
    }

    private var shared: Bool { AppGroup.container != nil }

    private var feedWritten: Bool {
        guard let folder = AppGroup.widgetFolder else { return false }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(WidgetFeed.fileName).path)
    }

    var body: some View {
        Section {
            status(tr("Widget inside the installed app", "الويدجت موجود داخل التطبيق المثبت"), ok: embedded)
            status(tr("Folder shared with the widget", "المجلد المشترك مع الويدجت"), ok: shared)
            status(tr("Projects sent to the widget", "المشاريع وصلت للويدجت"), ok: feedWritten)
            if let installed {
                LabeledContent(tr("Widgets on your screens", "ويدجت على شاشاتك"), value: "\(installed)")
            }
            Button {
                WidgetCenter.shared.reloadAllTimelines()
                refreshed = true
                load()
            } label: {
                Label(refreshed ? tr("Widgets refreshed", "تم تحديث الويدجت") : tr("Refresh the widgets", "تحديث الويدجت"),
                      systemImage: refreshed ? "checkmark" : "arrow.clockwise")
            }
        } header: {
            Text(tr("Home-screen widget", "ويدجت الشاشة الرئيسية"))
        } footer: {
            Text(help)
        }
        .task { load() }
    }

    private var help: String {
        if !embedded {
            return tr("This copy of the app has no widget: the tool that installed it removed it. In Sideloadly open the advanced options, make sure app extensions (PlugIns) are not removed, and install again. With a free Apple ID the widget needs one more App ID (at most 10 a week).",
                      "هذه النسخة من التطبيق بلا ويدجت: أداة التثبيت حذفته. في Sideloadly افتح الخيارات المتقدمة وتأكد أن حذف الإضافات (App extensions / PlugIns) غير مفعّل، ثم ثبّت من جديد. ومع Apple ID مجاني يحتاج الويدجت معرّف تطبيق إضافيًا (10 كحد أقصى أسبوعيًا).")
        }
        return tr("Touch and hold an empty spot on the Home Screen, tap Edit › Add Widget and search for 3Eplan. On the Lock Screen: touch and hold it › Customise › Lock Screen › add a widget. If 3Eplan isn't listed, open the app once, then restart the iPhone or iPad.",
                  "اضغط مطولًا على مكان فارغ في الشاشة الرئيسية، ثم «تعديل» › «إضافة أداة» وابحث عن 3Eplan. وفي شاشة القفل: اضغط عليها مطولًا › «تخصيص» › «شاشة القفل» › أضف أداة. إذا لم يظهر 3Eplan في القائمة افتح التطبيق مرة ثم أعد تشغيل الجهاز.")
    }

    private func status(_ title: String, ok: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(ok ? Color.green : Color.red)
        }
    }

    private func load() {
        WidgetCenter.shared.getCurrentConfigurations { result in
            let count: Int? = (try? result.get())?.count
            DispatchQueue.main.async { installed = count }
        }
    }
}
