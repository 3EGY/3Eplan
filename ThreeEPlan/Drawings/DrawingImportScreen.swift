import SwiftUI
import UIKit

/// A file (or a photo from the library) to open as a drawing
struct DrawingImportRequest: Identifiable {
    let id = UUID()
    var url: URL?
    var data: Data?
    var name: String

    static func file(_ url: URL) -> DrawingImportRequest {
        DrawingImportRequest(url: url, data: nil, name: url.deletingPathExtension().lastPathComponent)
    }

    static func photo(_ data: Data) -> DrawingImportRequest {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH-mm"
        return DrawingImportRequest(url: nil, data: data, name: tr("Plan photo ", "صورة مخطط ") + df.string(from: Date()))
    }
}

/// Opens a DXF, a PDF or a picture of a plan: shows what was found, lets the lines of pictures and scanned pages be
/// tuned, and saves the drawing in the app's folder.
struct DrawingImportScreen: View {
    let request: DrawingImportRequest
    var onSaved: (URL) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var reading = true
    @State private var failure: String?
    @State private var kind: DrawingFileKind?
    @State private var fileData = Data()
    @State private var name = ""
    @State private var drawing: CADDrawing?
    @State private var paths = DrawingPaths()
    @State private var viewport = DrawingViewport()
    // PDF
    @State private var pdf: CGPDFDocument?
    @State private var pageCount = 1
    @State private var page = 1
    @State private var vectorDrawing: CADDrawing?
    @State private var useScan = false
    // Pictures: photos and scanned pages
    @State private var picture: UIImage?
    @State private var gray: GrayImage?
    @State private var pointsPerPixel = 1.0
    @State private var threshold = 128.0
    @State private var autoThreshold = true
    @State private var minLength = 14.0
    @State private var straighten = true
    @State private var extracting = false
    @State private var run = 0
    @State private var saving = false

    private var findsLines: Bool { kind == .image || (kind == .pdf && useScan) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !reading, failure == nil {
                    settings
                        .frame(maxHeight: 300)
                }
            }
            .navigationTitle(tr("Open drawing", "فتح مخطط"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("Cancel", "إلغاء")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(tr("Save", "حفظ")) { save() }
                            .disabled(drawing == nil || extracting || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .task { await start() }
    }

    @ViewBuilder
    private var preview: some View {
        if let failure {
            ContentUnavailableView(tr("Can’t open this drawing", "تعذّر فتح هذا المخطط"), systemImage: "exclamationmark.triangle",
                                   description: Text(failure))
        } else if let drawing {
            ZStack(alignment: .topLeading) {
                DrawingCanvasView(drawing: drawing, paths: paths, underlay: findsLines ? picture : nil, showUnderlay: true,
                                  viewport: $viewport)
                if extracting {
                    ProgressView()
                        .padding(10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(10)
                }
            }
        } else if findsLines, let picture {
            Image(uiImage: picture).resizable().scaledToFit().opacity(0.5)
                .overlay { ProgressView(tr("Finding the lines…", "جاري استخراج الخطوط…")) }
        } else {
            ProgressView(tr("Reading the file…", "جاري قراءة الملف…"))
        }
    }

    private var settings: some View {
        Form {
            Section {
                TextField(tr("Drawing name", "اسم المخطط"), text: $name)
                if let drawing {
                    Text(summary(drawing)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if kind == .pdf {
                pdfSection
            }
            if findsLines {
                linesSection
            }
        }
    }

    private var pdfSection: some View {
        Section {
            if pageCount > 1 {
                Stepper(tr("Page \(page) of \(pageCount)", "صفحة \(page) من \(pageCount)"), value: $page, in: 1...pageCount)
                    .onChange(of: page) { _, newPage in loadPage(newPage) }
            }
            if (vectorDrawing?.lineCount ?? 0) > 0 {
                Toggle(tr("Find lines in the page picture", "استخرج الخطوط من صورة الصفحة"), isOn: $useScan)
                    .onChange(of: useScan) { _, scan in switchMode(scan: scan) }
            }
        } footer: {
            Text(useScan
                 ? tr("For scanned plans: the page is read as a picture and its lines are traced.",
                      "للمخططات الممسوحة ضوئيًا: تُقرأ الصفحة كصورة وتُستخرج خطوطها.")
                 : tr("Lines drawn in the PDF are used as they are (plans saved from AutoCAD).",
                      "تُستخدم الخطوط المرسومة في ملف PDF كما هي (المخططات المحفوظة من أوتوكاد)."))
        }
    }

    private var linesSection: some View {
        Section {
            Toggle(tr("Automatic darkness", "درجة الحبر تلقائيًا"), isOn: $autoThreshold)
                .onChange(of: autoThreshold) { _, _ in extract() }
            if !autoThreshold {
                VStack(alignment: .leading) {
                    Text(tr("Ink darker than \(Int(threshold))", "الحبر أغمق من \(Int(threshold))")).font(.caption)
                    Slider(value: $threshold, in: 10...245, step: 5, onEditingChanged: { editing in if !editing { extract() } })
                }
            }
            VStack(alignment: .leading) {
                Text(tr("Leave out lines shorter than \(Int(minLength)) px", "تجاهل الخطوط الأقصر من \(Int(minLength)) بكسل"))
                    .font(.caption)
                Slider(value: $minLength, in: 4...80, step: 2, onEditingChanged: { editing in if !editing { extract() } })
            }
            Toggle(tr("Straighten to horizontal and vertical", "اجعل الخطوط أفقية ورأسية تمامًا"), isOn: $straighten)
                .onChange(of: straighten) { _, _ in extract() }
        } header: {
            Text(tr("Lines from the picture", "الخطوط من الصورة"))
        } footer: {
            Text(tr("A sharp, straight photo of the plan on a flat surface works best. After saving, set the scale with a known distance.",
                    "أفضل نتيجة مع صورة واضحة ومستقيمة للمخطط على سطح مستوٍ. بعد الحفظ حدّد المقياس بمسافة معروفة."))
        }
    }

    private func summary(_ d: CADDrawing) -> String {
        var parts = [tr("\(d.lineCount) lines", "\(d.lineCount) خط")]
        if d.textCount > 0 { parts.append(tr("\(d.textCount) texts", "\(d.textCount) نص")) }
        if d.layers.count > 1 { parts.append(tr("\(d.layers.count) layers", "\(d.layers.count) طبقة")) }
        parts.append(d.scaleText)
        return parts.joined(separator: " · ")
    }

    // MARK: - Reading

    private func start() async {
        name = request.name
        let request = self.request
        let read: Result<Data, Error> = await Task.detached(priority: .userInitiated) { () -> Result<Data, Error> in
            if let data = request.data { return .success(data) }
            guard let url = request.url else { return .failure(CocoaError(.fileReadUnknown)) }
            return Result { try ExternalFile.read(url) }
        }.value
        switch read {
        case .failure(let error):
            fail(error.localizedDescription)
            return
        case .success(let data):
            fileData = data
        }
        let url = request.url ?? URL(fileURLWithPath: "photo.jpg")
        guard let kind = DrawingFileKind.of(url, data: fileData) else {
            fail(tr("Open a DXF, a PDF or a picture of a plan.", "افتح ملف DXF أو PDF أو صورة مخطط."))
            return
        }
        self.kind = kind
        switch kind {
        case .dxf: await readDXF()
        case .pdf: openPDF()
        case .image: await readPicture()
        }
    }

    private func fail(_ text: String) {
        reading = false
        failure = text
    }

    private func readDXF() async {
        let data = fileData
        let drawingName = name
        let result: Result<(CADDrawing, DrawingPaths), Error> = await Task.detached(priority: .userInitiated) {
            () -> Result<(CADDrawing, DrawingPaths), Error> in
            Result {
                let d = try DXFReader.read(data, name: drawingName)
                return (d, DrawingPaths.build(d))
            }
        }.value
        switch result {
        case .success(let (d, p)):
            show(d, p)
        case .failure(let error):
            fail(error.localizedDescription)
        }
    }

    private func show(_ d: CADDrawing, _ p: DrawingPaths, refit: Bool = true) {
        drawing = d
        paths = p
        if refit { viewport = DrawingViewport() }
        reading = false
    }

    private func openPDF() {
        guard let document = PDFDrawingReader.document(fileData), document.numberOfPages > 0 else {
            fail(tr("This PDF can’t be read.", "تعذّرت قراءة ملف PDF هذا."))
            return
        }
        pdf = document
        pageCount = document.numberOfPages
        loadPage(1)
    }

    private func loadPage(_ number: Int) {
        guard let document = pdf, let pdfPage = document.page(at: number) else { return }
        reading = true
        let drawingName = name
        Task.detached(priority: .userInitiated) {
            let lines = PDFDrawingReader.lines(pdfPage)
            let vector = PDFDrawingReader.drawing(lines, name: drawingName, pageNumber: number)
            let scanned = vector.lineCount < 30 && (lines.imageCount > 0 || vector.lineCount == 0)
            let vectorPaths = DrawingPaths.build(vector)
            await MainActor.run {
                vectorDrawing = vector
                useScan = scanned
                if scanned {
                    renderPage(pdfPage)
                } else {
                    show(vector, vectorPaths)
                }
            }
        }
    }

    private func switchMode(scan: Bool) {
        if scan {
            if let document = pdf, let pdfPage = document.page(at: page) { renderPage(pdfPage) }
        } else if let vector = vectorDrawing {
            show(vector, DrawingPaths.build(vector))
        }
    }

    private func renderPage(_ pdfPage: CGPDFPage) {
        reading = true
        Task.detached(priority: .userInitiated) {
            let rendered = PDFDrawingReader.render(pdfPage, maxSide: 2400)
            let grey = rendered.flatMap { DrawingRaster.gray($0.image) }
            await MainActor.run {
                guard let rendered, let grey else {
                    fail(tr("This page can’t be read as a picture.", "تعذّرت قراءة هذه الصفحة كصورة."))
                    return
                }
                picture = rendered.image
                gray = grey
                pointsPerPixel = rendered.pointsPerPixel
                drawing = nil
                extract(refit: true)
            }
        }
    }

    private func readPicture() async {
        let data = fileData
        let prepared: (UIImage, GrayImage)? = await Task.detached(priority: .userInitiated) { () -> (UIImage, GrayImage)? in
            guard let image = UIImage(data: data) else { return nil }
            let upright = DrawingRaster.upright(image, maxSide: 2400)
            guard let grey = DrawingRaster.gray(upright) else { return nil }
            return (upright, grey)
        }.value
        guard let prepared else {
            fail(tr("This picture can’t be read.", "تعذّرت قراءة هذه الصورة."))
            return
        }
        picture = prepared.0
        gray = prepared.1
        pointsPerPixel = 1
        extract(refit: true)
    }

    /// Finds the lines again with the current settings; only the newest result is shown
    private func extract(refit: Bool = false) {
        guard let gray else { return }
        run += 1
        let current = run
        extracting = true
        var options = LineExtractionOptions()
        options.threshold = autoThreshold ? nil : Int(threshold)
        options.minLength = minLength
        options.straighten = straighten
        let source: CADDrawing.Source = kind == .pdf ? .scan : .image
        let drawingName = name
        let scale = pointsPerPixel
        let pageNumber = page
        let isPDF = kind == .pdf
        Task.detached(priority: .userInitiated) {
            let result = LineExtractor.extract(gray, options: options)
            var found = LineExtractor.drawing(result, name: drawingName, source: source, unitsPerPixel: scale)
            if isPDF { found.detail = tr("Page \(pageNumber), lines from the picture", "صفحة \(pageNumber)، خطوط من الصورة") }
            let foundPaths = DrawingPaths.build(found)
            await MainActor.run {
                guard current == run else { return }
                extracting = false
                if autoThreshold { threshold = Double(result.threshold) }
                show(found, foundPaths, refit: refit || drawing == nil)
            }
        }
    }

    // MARK: - Saving

    private func save() {
        guard var d = drawing, let kind else { return }
        saving = true
        d.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        d.createdAt = Date()
        d.updatedAt = d.createdAt
        var files: [String: Data] = [:]
        let ext: String
        switch kind {
        case .dxf: ext = "dxf"
        case .pdf: ext = "pdf"
        case .image: ext = request.url?.pathExtension.lowercased() ?? "jpg"
        }
        let original = "original." + (ext.isEmpty ? "jpg" : ext)
        files[original] = fileData
        d.originalFile = original
        if findsLines, let picture, let jpeg = picture.jpegData(compressionQuality: 0.8) {
            files[DrawingLibrary.underlayFile] = jpeg
            d.underlayFile = DrawingLibrary.underlayFile
        } else {
            d.underlayFile = nil
            d.underlayRect = nil
        }
        let finished = d
        Task.detached(priority: .userInitiated) {
            let result = Result { try DrawingLibrary.create(finished, files: files) }
            await MainActor.run {
                saving = false
                switch result {
                case .success(let folder): onSaved(folder)
                case .failure(let error): failure = tr("Couldn’t save the drawing: ", "تعذّر حفظ المخطط: ") + error.localizedDescription
                }
            }
        }
    }
}
