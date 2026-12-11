import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Lighting files (declared in Info.plist)
    static let iesFile = UTType(importedAs: "com.essam.3E.plan.ies", conformingTo: .data)
    static let eulumdatFile = UTType(importedAs: "com.essam.3E.plan.eulumdat", conformingTo: .data)
}

/// A file of the lighting library
struct LightFile: Identifiable {
    /// The file's name, or "std:…" for the ready-made ones
    var id: String
    var photometry: Photometry
    /// Where it is; ready-made ones have no file
    var url: URL?
    /// In the app's own folder (not one a project brought along)
    var isMine = false

    var title: String { photometry.name.isEmpty ? Photometry.baseName(id) : photometry.name }

    var detail: String {
        var parts: [String] = []
        if !photometry.maker.isEmpty, photometry.maker != "3Eplan" { parts.append(photometry.maker) }
        parts.append("\(Int(photometry.lumens.rounded())) " + tr("lm", "لومن"))
        if photometry.watts > 0 { parts.append(LightText.number(photometry.watts, 1) + " " + tr("W", "واط")) }
        parts.append(LightText.degrees(photometry.beam))
        return parts.joined(separator: " · ")
    }
}

enum LightText {
    static func number(_ v: Double, _ digits: Int = 0) -> String {
        let text = String(format: "%.\(digits)f", v)
        return digits > 0 && text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    static func degrees(_ v: Double) -> String {
        v >= 355 ? tr("all around", "كل الاتجاهات") : "\(Int(v.rounded()))°"
    }

    static func share(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

/// The lighting library: IES and EULUMDAT files of lamps, in the app's folder in Files (IES Library/). Files put there
/// by hand are in it too. Files that lamps follow also travel inside the project file, under ies/.
final class IESLibrary: ObservableObject {
    static let shared = IESLibrary()
    static let projectFolder = "ies"
    static let builtIn: [LightFile] = BuiltInLights.all.compactMap { entry in
        BuiltInLights.photometry(entry.id).map { LightFile(id: entry.id, photometry: $0) }
    }

    @Published private(set) var files: [LightFile] = []
    /// Files that came with the open project and are not in the library
    @Published private(set) var guests: [LightFile] = []
    /// Files read before, until they change
    private var known: [String: (date: Date, photometry: Photometry)] = [:]

    init() { refresh() }

    /// All of them by name, for working the light out
    var photometry: [String: Photometry] {
        var out: [String: Photometry] = [:]
        for f in guests { out[f.id] = f.photometry }
        for f in files { out[f.id] = f.photometry }
        return out
    }

    func file(_ id: String) -> LightFile? {
        files.first { $0.id == id } ?? guests.first { $0.id == id } ?? Self.builtIn.first { $0.id == id }
    }

    private static func isLight(_ url: URL) -> Bool { Photometry.fileExtensions.contains(url.pathExtension.lowercased()) }

    private static func lightFiles(in folder: URL) -> [URL] {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                       options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let url as URL in all where isLight(url) { out.append(url) }
        return out
    }

    /// The library file of this name
    static func locate(_ id: String) -> URL? {
        guard !id.hasPrefix("std:"), !id.contains("/") else { return nil }
        let direct = AppFolders.lights.appendingPathComponent(id)
        if FileManager.default.fileExists(atPath: direct.path) { return direct }
        return lightFiles(in: AppFolders.lights).first { $0.lastPathComponent == id }
    }

    private func read(_ url: URL, mine: Bool) -> LightFile? {
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        let name = url.lastPathComponent
        if let k = known[url.path], k.date == date { return LightFile(id: name, photometry: k.photometry, url: url, isMine: mine) }
        guard let data = try? Data(contentsOf: url), let p = try? Photometry.read(data, fileName: name) else { return nil }
        known[url.path] = (date, p)
        return LightFile(id: name, photometry: p, url: url, isMine: mine)
    }

    /// Reads the folder again
    func refresh() {
        var seen = Set<String>()
        var out: [LightFile] = []
        for url in Self.lightFiles(in: AppFolders.lights) where seen.insert(url.lastPathComponent).inserted {
            if let f = read(url, mine: true) { out.append(f) }
        }
        files = out.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        guests.removeAll { g in files.contains { $0.id == g.id } }
    }

    /// Takes in the files kept with a project
    func useProject(_ folder: URL) {
        refresh()
        let urls = Self.lightFiles(in: folder.appendingPathComponent(Self.projectFolder, isDirectory: true))
        guests = urls.compactMap { read($0, mine: false) }.filter { g in !files.contains { $0.id == g.id } }
    }

    // MARK: - Adding and deleting

    struct Outcome {
        var added = 0
        var refused: [String] = []

        var text: String {
            var lines: [String] = []
            if added > 0 { lines.append(tr("Added to the library: \(added)", "أُضيف إلى المكتبة: \(added)")) }
            if !refused.isEmpty {
                lines.append(tr("Not lighting files (.ies, .ldt): ", "ليست ملفات إضاءة (ies أو ldt): ") + refused.prefix(6).joined(separator: "، "))
            }
            return lines.isEmpty ? tr("No lighting files here", "لا توجد ملفات إضاءة هنا") : lines.joined(separator: "\n")
        }
    }

    /// Copies files into the library: .ies and .ldt ones, folders of them, or ZIP files holding some
    func add(_ urls: [URL]) -> Outcome {
        var out = Outcome()
        try? FileManager.default.createDirectory(at: AppFolders.lights, withIntermediateDirectories: true)
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
                for inner in Self.lightFiles(in: url) {
                    keep(try? Data(contentsOf: inner), inner.lastPathComponent, &out)
                }
                continue
            }
            let data = try? ExternalFile.read(url)
            if url.pathExtension.lowercased() == "zip" {
                let entries = data.flatMap { try? ZipArchive.read($0) } ?? []
                var any = false
                for e in entries {
                    let name = (e.path as NSString).lastPathComponent
                    guard Photometry.fileExtensions.contains((name as NSString).pathExtension.lowercased()) else { continue }
                    any = true
                    keep(e.data, name, &out)
                }
                if !any { out.refused.append(url.lastPathComponent) }
            } else {
                keep(data, url.lastPathComponent, &out)
            }
        }
        refresh()
        return out
    }

    private func keep(_ data: Data?, _ name: String, _ out: inout Outcome) {
        let isNamed = Photometry.fileExtensions.contains((name as NSString).pathExtension.lowercased())
        guard isNamed, let data, (try? Photometry.read(data, fileName: name)) != nil else {
            out.refused.append(name)
            return
        }
        do {
            try data.write(to: AppFolders.lights.appendingPathComponent(name), options: .atomic)
            out.added += 1
        } catch {
            out.refused.append(name)
        }
    }

    func delete(_ file: LightFile) {
        guard file.isMine, let url = file.url else { return }
        try? FileManager.default.removeItem(at: url)
        refresh()
    }
}

// MARK: - How a lamp's light spreads

/// The usual picture of a lamp's light: straight down at the bottom, along the lamp full and across it dashed
struct LightCurveView: View {
    let curve: Photometry.Curve
    var color = Color.orange

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let r = side / 2 - 3
            let m = CGPoint(x: size.width / 2, y: size.height / 2)
            let grid = Color.primary.opacity(0.16)
            for k in [0.5, 1.0] {
                let box = CGRect(x: m.x - r * k, y: m.y - r * k, width: 2 * r * k, height: 2 * r * k)
                context.stroke(Path(ellipseIn: box), with: .color(grid), lineWidth: 1)
            }
            for a in [0.0, 45, 90, 135] {
                let x = sin(a * .pi / 180) * r, y = cos(a * .pi / 180) * r
                var line = Path()
                line.move(to: CGPoint(x: m.x - x, y: m.y - y))
                line.addLine(to: CGPoint(x: m.x + x, y: m.y + y))
                context.stroke(line, with: .color(grid), lineWidth: 0.7)
            }
            let full = outline(curve.c0, curve.c180, m, r)
            context.fill(full, with: .color(color.opacity(0.28)))
            context.stroke(full, with: .color(color), lineWidth: 1.6)
            let across = outline(curve.c90, curve.c270, m, r)
            context.stroke(across, with: .color(color), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2.5]))
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func outline(_ right: [Double], _ left: [Double], _ m: CGPoint, _ r: Double) -> Path {
        let top = max(curve.peak, 1e-9)
        func point(_ i: Int, _ v: Double, _ side: Double) -> CGPoint {
            let a = curve.gamma[i] * .pi / 180
            let d = v / top * r
            return CGPoint(x: m.x + side * sin(a) * d, y: m.y + cos(a) * d)
        }
        var points: [CGPoint] = []
        for i in right.indices where i < curve.gamma.count { points.append(point(i, right[i], 1)) }
        for i in left.indices.reversed() where i < curve.gamma.count { points.append(point(i, left[i], -1)) }
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for p in points.dropFirst() { path.addLine(to: p) }
        path.closeSubpath()
        return path
    }
}

// MARK: - The library's screen

/// The library, to look after or to pick a file from (it needs a NavigationStack around it)
struct IESLibraryList: View {
    var chosen: String?
    var pick: ((LightFile) -> Void)?

    @ObservedObject var library = IESLibrary.shared
    @State private var importing = false
    @State private var message: String?
    @State private var search = ""

    private func matches(_ f: LightFile) -> Bool {
        let term = search.trimmingCharacters(in: .whitespaces)
        if term.isEmpty { return true }
        let texts = [f.title, f.id, f.photometry.maker, f.photometry.code]
        return texts.contains { $0.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        List {
            actions
            mine
            ready
        }
        .navigationTitle(tr("Lighting library (IES)", "مكتبة الإضاءة (IES)"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: Text(tr("Search", "بحث")))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.iesFile, .eulumdatFile, .zip, .folder, .data], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): message = library.add(urls).text
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert(tr("Lighting library", "مكتبة الإضاءة"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(tr("OK", "حسنًا")) {}
        } message: {
            Text(message ?? "")
        }
        .onAppear { library.refresh() }
    }

    private var actions: some View {
        Section {
            Button { importing = true } label: {
                Label(tr("Import files", "استيراد ملفات"), systemImage: "square.and.arrow.down")
            }
            Button { AppFolders.openInFiles(AppFolders.lights) } label: {
                Label(tr("Show the folder in Files", "اعرض المجلد في تطبيق الملفات"), systemImage: "folder")
            }
        } footer: {
            Text(tr("IES or LDT files from the lamp’s maker, a folder of them or a ZIP. They are kept in “3Eplan › IES Library” in Files.",
                    "ملفات IES أو LDT من موقع الشركة المصنّعة للمبة، أو مجلد أو ملف ZIP بها. تُحفظ في «3Eplan › IES Library» في تطبيق الملفات."))
        }
    }

    @ViewBuilder
    private var mine: some View {
        let list = (library.files + library.guests).filter(matches)
        Section(tr("My files", "ملفاتي")) {
            if list.isEmpty {
                Text(tr("No files yet", "لا توجد ملفات بعد")).foregroundStyle(.secondary)
            }
            ForEach(list) { file in
                row(file).swipeActions {
                    if file.isMine {
                        Button(tr("Delete", "حذف"), role: .destructive) { library.delete(file) }
                    }
                }
            }
        }
    }

    private var ready: some View {
        Section(tr("Ready-made", "جاهزة")) {
            ForEach(IESLibrary.builtIn.filter(matches)) { file in row(file) }
        }
    }

    @ViewBuilder
    private func row(_ file: LightFile) -> some View {
        if let pick {
            Button { pick(file) } label: {
                HStack {
                    LightFileRow(file: file)
                    if chosen == file.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink { LightFileDetail(file: file) } label: { LightFileRow(file: file) }
        }
    }
}

private struct LightFileRow: View {
    let file: LightFile

    var body: some View {
        HStack(spacing: 12) {
            LightCurveView(curve: file.photometry.curve).frame(width: 50, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: file.title)
                Text(verbatim: file.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if file.photometry.format != .made {
                TradeBadge(text: file.photometry.format.rawValue.uppercased())
            }
        }
        .contentShape(Rectangle())
    }
}

struct LightFileDetail: View {
    let file: LightFile

    private var rows: [(String, String)] {
        let p = file.photometry
        var out: [(String, String)] = []
        func add(_ title: String, _ value: String) { if !value.isEmpty { out.append((title, value)) } }
        add(tr("Maker", "الشركة"), p.maker)
        add(tr("Code", "الكود"), p.code)
        add(tr("Lamp", "اللمبة"), p.lamp)
        add(tr("Light", "شدة الإضاءة"), "\(Int(p.lumens.rounded())) " + tr("lm", "لومن"))
        if p.watts > 0 {
            add(tr("Power", "القدرة"), LightText.number(p.watts, 1) + " " + tr("W", "واط"))
            add(tr("Efficacy", "الكفاءة"), "\(Int((p.lumens / p.watts).rounded())) " + tr("lm/W", "لومن/واط"))
        }
        if let k = p.kelvin { add(tr("Colour of light", "لون الضوء"), "\(Int(k)) K") }
        if let c = p.cri { add("CRI", String(c)) }
        add(tr("Beam angle", "زاوية الضوء"), LightText.degrees(p.beam))
        add(tr("Spread", "انتشار الضوء"), LightText.degrees(p.field))
        add(tr("Strongest", "أعلى شدة"), "\(Int(p.peak.rounded())) " + tr("cd", "كانديلا"))
        return out
    }

    var body: some View {
        List {
            Section {
                LightCurveView(curve: file.photometry.curve).frame(height: 240).frame(maxWidth: .infinity)
            }
            Section {
                ForEach(rows.indices, id: \.self) { k in LabeledContent(rows[k].0, value: rows[k].1) }
            }
            if let url = file.url {
                Section { ShareLink(item: url) { Label(tr("Share the file", "مشاركة الملف"), systemImage: "square.and.arrow.up") } }
            }
        }
        .navigationTitle(Text(verbatim: file.title))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The library as a sheet of its own
struct IESLibrarySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            IESLibraryList()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done", "تم")) { dismiss() }.fontWeight(.semibold) } }
        }
    }
}
