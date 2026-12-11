import Foundation

/// The project in one HTML file, to look at only: the plan by its layers, and the model lit by its lamps, worked by its
/// switches, at the times of day. The page script (viewer.js, built from the web site) lights the model itself from the
/// light worked out here, the way `LightBaker.colors` does, so it needs nothing else to open.
enum ProjectViewer {
    /// The light of the file: the lamps and windows first, then the sun at each time of day that has it
    final class Job {
        let baker: LightBaker
        let moments: [(moment: DayLight.Moment, day: DayLight)]
        private let sunny: [Int]
        private var next = 0
        private var working = false
        private var baseDone = false
        private(set) var suns: [String: (cast: [Float], given: [Float])] = [:]

        init(plan: FloorPlanData, design: TradeDesign, photometry: [String: Photometry] = [:], points: Int, reuse: LightBaker? = nil) {
            baker = LightBaker(plan: plan, design: design, photometry: photometry, points: points, reuse: reuse)
            baker.setSun(nil)
            let north = plan.north?.unit
            let list: [(moment: DayLight.Moment, day: DayLight)] = DayLight.moments.map {
                (moment: $0, day: DayLight.at(hour: $0.hour, amount: 1, north: north))
            }
            moments = list
            sunny = list.indices.filter { list[$0].day.sun != nil }
        }

        var isDone: Bool { baker.isDone && next >= sunny.count && !working }

        var progress: Double {
            if isDone { return 1 }
            let parts = 1 + 0.3 * Double(sunny.count)
            if !baseDone { return baker.progress / parts }
            return min((1 + 0.3 * (Double(next) + (working ? baker.progress : 0))) / parts, 0.99)
        }

        /// Works for about this long; 1 when all is worked out
        @discardableResult
        func step(seconds: Double) -> Double {
            let start = Date()
            while !isDone {
                let left = seconds - Date().timeIntervalSince(start)
                if left <= 0 { break }
                if !baker.isDone {
                    baker.step(seconds: left)
                    continue
                }
                baseDone = true
                if working {
                    if let sun = baker.bakedSun { suns[moments[sunny[next]].moment.id] = sun }
                    working = false
                    next += 1
                    continue
                }
                baker.setSun(moments[sunny[next]].day.sun)
                working = true
            }
            return progress
        }

        func finishAll() {
            while !isDone { step(seconds: 60) }
        }
    }

    // MARK: - What the page is given

    struct Layer: Encodable {
        var id: String
        var title: String
        var section: String
        var color: String
    }

    struct Room: Encodable {
        var id: String
        var name: String
        var area: Double
        var height: Double
        var floorPolygon: [Vec2]
    }

    struct Wall: Encodable {
        var id: String
        var start: Vec2
        var end: Vec2
        var height: Double
        var outward: Vec2
    }

    struct Lamp: Encodable {
        var id: UUID
        var code: String
        var title: String
        var room: String?
        var roomId: String?
        var at: Vec3
        /// Linear colour of one lumen, as the light is summed
        var rgb: [Double]
        /// On screen
        var color: String
        var lumens: Double
        var watts: Double
        var kelvin: Double
        var maintenance: Double
        /// Its own dimming, 0…1
        var level: Double
        var beam: Double
        var shape: String
        /// Why it cannot light yet, in words
        var problem: String?
        var switches: [UUID]
        var gang: Int
    }

    struct Switch: Encodable {
        var id: UUID
        var code: String
        var title: String
        var room: String?
        var at: Vec3
        var outward: Vec2
        /// Across the wall, metres
        var width: Double
        var dimmer: Bool
        /// The lamps of each button
        var gangs: [[UUID]]
        /// The other ends of two-way switches
        var partners: [UUID]
        var problem: String?
    }

    struct Moment: Encodable {
        var id: String
        var title: String
        var hour: Double
        var share: Double
        var sunLux: Double
        var skyLux: Double
        var fillLux: Double
        var sunRGB: [Double]
        var skyRGB: [Double]
        var background: String
        /// The sun's light given to each room, when it is up
        var given: [Float]?
    }

    struct State: Encodable {
        var off: [String]
        var levels: [String: Double]
        var needsRuns: Bool
        var moment: String
    }

    struct Source: Encodable {
        var lamp: UUID?
        var sky: Double
        var count: Int
    }

    struct Meta: Encodable {
        var format = 1
        var app: String
        var name: String
        var lang: String
        var stamp: String
        var created: String
        var exported: String
        var bounds: [Double]
        var layers: [Layer]
        var rooms: [Room]
        var walls: [Wall]
        var finishes: [String: String]
        var lamps: [Lamp]
        var switches: [Switch]
        var beams: [LightBaker.Beam]
        var moments: [Moment]
        var state: State
        var points: Int
        var meshLamps: [UUID]
        var sources: [Source]
        /// Name → offset and length in the bytes after the header
        var chunks: [String: [Int]]
    }

    // MARK: - The package

    /// "E3V1", the header's length (4 bytes, little end first), the header (JSON), then the chunks it lists, each
    /// starting on a multiple of 4: the plan (SVG), the lit model (GLB), and the light of each point
    static func package(_ job: Job, plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp, state: LightingState) -> Data {
        let mesh = job.baker.mesh
        let n = mesh.count
        let drawing = PlanDrawing.build(plan: plan, design: design, stamp: stamp)
        var body = Data()
        var chunks: [String: [Int]] = [:]
        func add(_ name: String, _ data: Data) {
            chunks[name] = [body.count, data.count]
            body.append(data)
            while body.count % 4 != 0 { body.append(0) }
        }
        func bytes<T>(_ list: [T]) -> Data { list.withUnsafeBytes { Data($0) } }

        add("svg", Data(drawing.svg().utf8))
        add("glb", mesh.model.glb())
        add("room", bytes(mesh.room))
        add("up", bytes((0..<n).map { Int8(max(-127, min(127, (mesh.normal[$0 * 3 + 2] * 127).rounded()))) }))
        let baked = job.baker.baked
        add("shade", bytes(baked.shade.map { UInt8(max(0, min(255, ($0 * 255).rounded()))) }))
        var borrow: [Int32] = [], glow: [Int32] = []
        for v in 0..<n {
            if Int(mesh.borrow[v]) != v { borrow += [Int32(v), mesh.borrow[v]] }
            if mesh.lamp[v] >= 0 { glow += [Int32(v), Int32(mesh.lamp[v])] }
        }
        add("borrow", bytes(borrow))
        add("glow", bytes(glow))
        // Each source's points as steps from the one before, and its light there on a scale of powers of two
        var steps: [UInt32] = [], light: [UInt16] = []
        var sources: [Source] = []
        for s in baked.sources {
            var last: Int32 = 0
            for (k, p) in s.points.enumerated() {
                steps.append(UInt32(k == 0 ? p : p - last))
                last = p
                light.append(quantize(s.cast[k]))
            }
            sources.append(Source(lamp: s.lamp, sky: s.sky, count: s.points.count))
        }
        add("points", bytes(steps))
        add("cast", bytes(light))
        for (id, sun) in job.suns.sorted(by: { $0.key < $1.key }) {
            add("sun." + id, bytes(sun.cast.map { UInt8(max(0, min(255, ($0 * 255).rounded()))) }))
        }

        let meta = Meta(app: stamp.appLine, name: stamp.projectName, lang: tr("en", "ar"), stamp: stamp.line, created: stamp.createdLine,
                        exported: stamp.exportLine,
                        bounds: [drawing.bounds.min.x, drawing.bounds.min.y, drawing.bounds.max.x, drawing.bounds.max.y],
                        layers: drawing.usedLayers.map { Layer(id: $0.id, title: $0.title, section: $0.section, color: $0.color.hex) },
                        rooms: plan.rooms.map { Room(id: $0.id, name: $0.name, area: $0.area, height: $0.height, floorPolygon: $0.floorPolygon) },
                        walls: plan.walls.map { Wall(id: $0.id, start: $0.start, end: $0.end, height: $0.height, outward: $0.outward) },
                        finishes: Dictionary(design.finishes.compactMap { f in f.floor.map { (f.roomId, $0) } }, uniquingKeysWith: { a, _ in a }),
                        lamps: lamps(plan: plan, design: design), switches: switches(plan: plan, design: design),
                        beams: job.baker.beams, moments: moments(job), state: viewerState(state),
                        points: n, meshLamps: mesh.lampIds, sources: sources, chunks: chunks)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "0", negativeInfinity: "0", nan: "0")
        var head = (try? encoder.encode(meta)) ?? Data("{}".utf8)
        while head.count % 4 != 0 { head.append(0x20) }
        var out = Data("E3V1".utf8)
        let length = UInt32(head.count)
        out.append(contentsOf: [UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), UInt8((length >> 16) & 0xFF), UInt8(length >> 24)])
        out.append(head)
        out.append(body)
        return out
    }

    /// Lux for one lumen as a 16-bit step on a scale of powers of two, from 2⁻²⁶ to 2⁶; 0 is none.
    /// The page reads it back as 2^(q / 2048 − 26).
    static func quantize(_ value: Float) -> UInt16 {
        guard value.isFinite, value > 0 else { return 0 }
        let q = ((log2(Double(value)) + 26) * 2048).rounded()
        return UInt16(max(1, min(65535, q)))
    }

    static func unquantize(_ q: UInt16) -> Float {
        q == 0 ? 0 : Float(pow(2, Double(q) / 2048 - 26))
    }

    private static func lamps(plan: FloorPlanData, design: TradeDesign) -> [Lamp] {
        LightingCircuits.build(design).lamps.compactMap { lamp in
            guard let item = design.item(lamp.id) else { return nil }
            let spec = item.lightSpec
            let c = spec.rgb
            return Lamp(id: lamp.id, code: item.code, title: item.catalog.title, room: item.roomId.flatMap { plan.room($0)?.name },
                        roomId: item.roomId, at: item.position, rgb: [c.r, c.g, c.b], color: spec.swatch, lumens: spec.lumens, watts: spec.watts,
                        kelvin: spec.kelvin, maintenance: spec.maintenance, level: spec.level, beam: spec.beam, shape: spec.shape.rawValue,
                        problem: lamp.problem?.title, switches: lamp.switches, gang: lamp.gang)
        }
    }

    private static func switches(plan: FloorPlanData, design: TradeDesign) -> [Switch] {
        LightingCircuits.build(design).switches.compactMap { s in
            guard let item = design.item(s.id) else { return nil }
            let outward = item.wallId.flatMap { plan.wall($0)?.outward } ?? Vec2(0, 0)
            return Switch(id: s.id, code: item.code, title: item.catalog.title, room: item.roomId.flatMap { plan.room($0)?.name },
                          at: item.position, outward: outward, width: item.resolvedSize.x, dimmer: item.typeId == "el.swdim",
                          gangs: s.gangs, partners: s.partners, problem: s.problem?.title)
        }
    }

    private static func moments(_ job: Job) -> [Moment] {
        job.moments.map { m in
            let d = m.day
            let sun = job.suns[m.moment.id]
            return Moment(id: m.moment.id, title: m.moment.title, hour: m.moment.hour, share: d.share,
                          sunLux: sun == nil ? 0 : d.sunLux, skyLux: d.skyLux, fillLux: d.fillLux,
                          sunRGB: [d.sunRGB.r, d.sunRGB.g, d.sunRGB.b], skyRGB: [d.skyRGB.r, d.skyRGB.g, d.skyRGB.b],
                          background: d.background.hex, given: sun?.given)
        }
    }

    /// The switches as they are now; the file opens at night, when the lamps show best
    private static func viewerState(_ s: LightingState) -> State {
        State(off: s.off.sorted(), levels: s.levels, needsRuns: s.needsRuns, moment: "night")
    }

    // MARK: - The page

    /// The HTML file: the package (deflated, in base 64) and the page script
    static func page(title: String, script: String, packed: String) -> String {
        let lang = tr("en", "ar")
        let safe = script.replacingOccurrences(of: "</script", with: "<\\/script")
        return """
        <!DOCTYPE html>
        <html lang="\(lang)" dir="\(lang == "ar" ? "rtl" : "ltr")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta name="generator" content="3Eplan">
        <title>\(PlanDrawing.escape(title))</title>
        <style>html,body{margin:0;height:100%;background:#0c0f16;color:#e9edf5;font-family:-apple-system,"Segoe UI",Tahoma,"Noto Sans Arabic",sans-serif}#e3boot{display:grid;place-items:center;height:100%;padding:24px;box-sizing:border-box;text-align:center;font-size:16px}#e3boot small{display:block;margin-top:10px;font-size:13px;opacity:.65;max-width:420px;line-height:1.6;animation:e3late 0s 2.5s both}@keyframes e3late{from{visibility:hidden}to{visibility:visible}}</style>
        </head>
        <body>
        <div id="e3boot"><div>\(PlanDrawing.escape(tr("Opening the project…", "جارٍ فتح المشروع…")))<small>\(PlanDrawing.escape(hint))</small></div></div>
        <script type="application/octet-stream" id="e3data">\(packed)</script>
        <script>\(safe)</script>
        </body>
        </html>

        """
    }

    /// Shown until the page script starts: some file previews (in chat apps, or Quick Look) do not run pages
    static var hint: String {
        tr("If this stays, open the file in a web browser: Chrome, Safari, Edge or Firefox.",
           "لو بقيت هذه الرسالة، افتح الملف في متصفح: Chrome أو Safari أو Edge أو Firefox.")
    }

    static func fileName(_ stamp: ExportStamp) -> String { stamp.fileBase + "_Viewer.html" }
}
