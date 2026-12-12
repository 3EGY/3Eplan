import SwiftUI

/// Export center: each file on its own (layered PDF, DXF, image, takeoff, lists) or everything in one package.
/// Files are named after the project as saved, and 3Eplan with the export date and time is printed inside each one.
struct ExportSheet: View {
    let project: Project
    /// Project folder, for the photos and the original scan in the full package
    var projectDir: URL?

    @Environment(\.dismiss) private var dismiss
    @State private var working: ExportKind?
    @State private var shared: SharedFiles?
    /// The viewer file just made, opened in the app
    @State private var viewing: SharedFiles?
    @State private var errorText: String?
    /// How far the viewer's light has been worked out
    @State private var percent = 0.0

    private var stamp: ExportStamp { ExportDocuments.prepared(project).stamp }
    private var layerCount: Int { PlanLayers.all.count }
    private var hasLists: Bool { !project.design.items.isEmpty || !project.design.routes.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "seal.fill").font(.title2).foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name).font(.headline)
                                Text(tr("File name: ", "اسم الملف: ") + stamp.fileBase).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(tr("Printed inside every file:", "يُطبع داخل كل ملف:")).font(.caption.weight(.semibold))
                        Text("3Eplan · \(project.name) · " + tr("created ", "أُنشئ ") + stamp.createdText + " · "
                             + tr("exported ", "صُدِّر ") + tr("<date and time of export>", "<تاريخ ووقت التصدير>"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    row(.viewer, icon: "lightbulb.max.fill", color: .orange, title: tr("Project viewer (HTML)", "ملف عرض المشروع (HTML)"),
                        detail: tr("One file that opens in any browser, with no app: the plan by its layers and the lit 3D model. Turn the lamps on and off from their switches, pick the time of day, walk into the rooms. For viewing only.",
                                   "ملف واحد يفتح في أي متصفح بدون تطبيق: المخطط بطبقاته والمجسم ثلاثي الأبعاد مضاءً. شغّل اللمبات وأطفئها من مفاتيحها، واختر وقت اليوم، وادخل الغرف. للعرض فقط."),
                        file: ProjectViewer.fileName(stamp))
                } header: {
                    Text(tr("Interactive viewer", "ملف العرض التفاعلي"))
                } footer: {
                    Text(tr("Works the light out first: it takes a little while.", "يحسب الإضاءة أولًا، فيأخذ بعض الوقت."))
                }

                Section {
                    row(.pdf, icon: "doc.richtext", color: .red, title: tr("Layered PDF", "PDF بالطبقات"),
                        detail: tr("\(layerCount) layers: architecture and every trade, existing and proposed. A page per trade and a layers index. Show or hide layers in any PDF reader.",
                                   "\(layerCount) طبقة: المعماري وكل التخصصات (قائم ومقترح)، وصفحة لكل تخصص وفهرس للطبقات. يمكن إظهار الطبقات وإخفاؤها في أي قارئ PDF."),
                        file: stamp.fileName("pdf"))
                    row(.dxf, icon: "square.3.layers.3d", color: .orange, title: tr("AutoCAD DXF", "ملف DXF لأوتوكاد"),
                        detail: tr("AutoCAD 2007, UTF-8, millimetres. The same \(layerCount) layers, with a title block.",
                                   "أوتوكاد 2007، UTF-8، بالمليمتر. الطبقات نفسها (\(layerCount) طبقة) مع لوحة بيانات."),
                        file: stamp.fileName("dxf"))
                    row(.png, icon: "photo", color: .green, title: tr("Plan image", "صورة المخطط"),
                        detail: tr("Dimensioned plan with the elements of every trade", "المخطط بالأبعاد مع عناصر كل التخصصات"),
                        file: stamp.fileName("png"))
                    row(.model3D, icon: "cube.transparent", color: .mint, title: tr("3D model with every trade", "المجسم ثلاثي الأبعاد بكل التخصصات"),
                        detail: tr("GLB, OBJ and USDZ: walls, floors, ceilings, doors and windows, and every electrical, plumbing, carpentry and furnishing element and route, each with its code, type, system, room, height, size and notes.",
                                   "GLB وOBJ وUSDZ: الحوائط والأرضيات والأسقف والأبواب والشبابيك، وكل عناصر ومسارات الكهرباء والسباكة والنجارة والفرش، ولكل عنصر كوده ونوعه وشبكته وغرفته وارتفاعه ومقاسه وملاحظاته."),
                        file: stamp.fileBase + "_3D.glb")
                } header: {
                    Text(tr("Drawings", "الرسومات"))
                }

                Section {
                    row(.xlsx, icon: "tablecells", color: .teal, title: tr("Quantity takeoff (Excel)", "حصر الكميات (Excel)"),
                        detail: tr("Summary, a sheet per trade, rooms and surfaces, elements", "ملخص، ورقة لكل تخصص، الغرف والأسطح، العناصر"),
                        file: stamp.fileName("xlsx"))
                    if hasLists {
                        row(.csv, icon: "list.bullet.rectangle", color: .indigo, title: tr("Element and route lists (CSV)", "قوائم العناصر والمسارات (CSV)"),
                            detail: tr("For spreadsheets and other programs", "للجداول والبرامج الأخرى"),
                            file: TradeExport.elementsFile(stamp))
                    }
                } header: {
                    Text(tr("Quantities", "الحصر"))
                }

                Section {
                    row(.project, icon: "shippingbox.fill", color: .purple, title: tr("Project file (.3EQTO)", "ملف المشروع (.3EQTO)"),
                        detail: tr("The whole project with all its details: plan, elements, photos, the original scan and the room map. Open it on another iPhone with 3Eplan, or keep it as a backup.",
                                   "المشروع كاملًا بكل تفاصيله: المخطط والعناصر والصور والمسح الأصلي وخريطة الغرف. افتحه على آيفون آخر فيه 3Eplan، أو احتفظ به كنسخة احتياطية."),
                        file: ProjectPackage.fileName(project.name))
                } header: {
                    Text(tr("Project", "المشروع"))
                }

                Section {
                    row(.package, icon: "doc.zipper", color: .blue, title: tr("Full package (ZIP)", "الحزمة الكاملة (ZIP)"),
                        detail: tr("Everything above, plus the 3D model with every trade (GLB / OBJ), the empty-room whitebox (OBJ / USDA / GLB), photos, scene.json and a guide for AI tools",
                                   "كل ما سبق، مع المجسم ثلاثي الأبعاد بكل التخصصات (GLB / OBJ)، والغرفة الفارغة (OBJ / USDA / GLB) والصور وملف scene.json ودليل لأدوات الذكاء الاصطناعي"),
                        file: stamp.fileName("zip"))
                } footer: {
                    Text(tr("AirDrop it to your computer or save it to Files. Open the PDF layers panel or the DXF layer manager to turn layers on and off.",
                            "أرسله إلى الكمبيوتر بـ AirDrop أو احفظه في الملفات. افتح لوحة الطبقات في PDF أو مدير الطبقات في DXF لإظهار الطبقات وإخفائها."))
                }

                Section {
                    Button {
                        AppFolders.openInFiles(AppFolders.exports(for: project.name))
                    } label: {
                        Label(tr("Show in Files", "اعرضها في الملفات"), systemImage: "folder")
                    }
                } footer: {
                    Text(tr("Every exported file is also kept in Files: ", "كل ملف تصدّره يُحفظ أيضًا في تطبيق الملفات: ")
                         + tr("On My iPhone › ", "على الـ iPhone › ") + AppFolders.displayPath(AppFolders.exports(for: project.name)))
                }

                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red) }
                }
            }
            .navigationTitle(tr("Export center", "مركز التصدير"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Done", "تم")) { dismiss() }
                }
            }
            .sheet(item: $shared) { files in ShareSheet(items: files.urls) }
            .sheet(item: $viewing) { files in ViewerPreview(url: files.urls[0]) }
            .task {
                if DemoMode.screen == "exportviewer" { export(.viewer) }
            }
        }
    }

    private func row(_ kind: ExportKind, icon: String, color: Color, title: String, detail: String, file: String) -> some View {
        Button {
            export(kind)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(color)
                    .frame(width: 40, height: 40).background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(file).font(.caption2.monospaced()).foregroundStyle(.blue).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 4)
                if working == kind {
                    if kind == .viewer, percent > 0 {
                        Text("\(Int(percent * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                } else {
                    Image(systemName: "square.and.arrow.up").foregroundStyle(.blue)
                }
            }
            .padding(.vertical, 4)
        }
        .disabled(working != nil)
    }

    private func export(_ kind: ExportKind) {
        working = kind
        errorText = nil
        let project = self.project
        let dir = projectDir
        let settings = SettingsStore.current
        var light = ExportDocuments.ViewerLight()
        if kind == .viewer {
            percent = 0
            if let dir { IESLibrary.shared.useProject(dir) }
            light.photometry = IESLibrary.shared.photometry
            light.state = LightingModel.savedState(project.id)
            if DemoMode.isActive { light.points = 30_000 }
            light.progress = { p in Task { @MainActor in percent = p } }
        }
        Task.detached(priority: .userInitiated) {
            do {
                let made = try ExportDocuments.make(kind, project: project, projectDir: dir, settings: settings, light: light)
                let urls = kind == .project ? made : AppFolders.keep(made, projectName: project.name)
                await MainActor.run {
                    working = nil
                    if kind == .viewer, !urls.isEmpty {
                        viewing = SharedFiles(urls: urls)
                    } else {
                        shared = SharedFiles(urls: urls)
                    }
                }
            } catch {
                await MainActor.run {
                    working = nil
                    errorText = tr("Export failed: ", "تعذّر التصدير: ") + error.localizedDescription
                }
            }
        }
    }
}

struct SharedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
