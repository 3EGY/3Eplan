import FoundationEssentials
import WASILibc

// Realistic lighting: the lighting library (.ies and .ldt files), switches and their lamps, and the light worked out
// on every surface of the project

extension Session {
    /// Lighting files handed over by the page, by their names
    nonisolated(unsafe) static var photometry: [String: Photometry] = [:]
    nonisolated(unsafe) static var baker: LightBaker?
    /// A ZIP of lighting files being read
    nonisolated(unsafe) static var archive: [ZipArchive.Entry] = []
}

/// A file of the lighting library, for the page
private struct LightFile: Encodable {
    var id: String
    var name: String
    var maker: String
    var code: String
    var lamp: String
    var format: String
    var lumens: Double
    var watts: Double
    var beam: Double
    var field: Double
    var kelvin: Double?
    var cri: Int?
    var length: Double
    var width: Double
    var curve: Photometry.Curve

    init(_ id: String, _ p: Photometry) {
        self.id = id
        name = p.name
        maker = p.maker
        code = p.code
        lamp = p.lamp
        format = p.format.rawValue
        lumens = p.lumens
        watts = p.watts
        beam = p.beam
        field = p.field
        kelvin = p.kelvin
        cri = p.cri
        length = p.length
        width = p.width
        curve = p.curve
    }
}

extension Bridge {
    private struct StateIn: Decodable {
        var state: LightingState?
        var points: Int?
        var ms: Double?
        var now: LightingState { state ?? LightingState() }
    }

    private struct SpecIn: Decodable { var spec: LightSpec }
    private struct ItemIn: Decodable { var id: UUID }

    static func registerLighting(_ t: inout [String: Handler]) {
        registerLightLibrary(&t)
        registerLamps(&t)
        registerLinks(&t)
        registerLightScene(&t)
    }

    // MARK: - The library

    private static func registerLightLibrary(_ t: inout [String: Handler]) {
        t["ies.add"] = { data in
            let p = try Photometry.read(data, fileName: argument)
            Session.photometry[argument] = p
            return try json(LightFile(argument, p))
        }
        t["ies.remove"] = { _ in
            Session.photometry[argument] = nil
            return try json(Nothing())
        }
        t["ies.builtin"] = { _ in
            try json(BuiltInLights.all.compactMap { e in BuiltInLights.photometry(e.id).map { LightFile(e.id, $0) } })
        }
        t["ies.text"] = { _ in
            guard let p = Session.photometry[argument] ?? BuiltInLights.photometry(argument) else { throw Refusal(tr("This file is no longer in the library", "هذا الملف لم يعد في المكتبة")) }
            return .bytes(Data(p.iesText().utf8))
        }
        t["ies.zip"] = { data in
            Session.archive = try ZipArchive.read(data).filter { e in
                let path = e.path.lowercased()
                return Photometry.fileExtensions.contains { path.hasSuffix("." + $0) }
            }
            return try json(Session.archive.map(\.path))
        }
        t["ies.entry"] = { _ in
            guard let i = Int(argument), Session.archive.indices.contains(i) else { return .bytes(Data()) }
            return .bytes(Session.archive[i].data)
        }
    }

    // MARK: - Lamps and switches

    private struct Choice: Encodable {
        var id: String
        var title: String
        var value: Double
        var second: Double
    }

    private struct Choices: Encodable {
        var bulbs: [Choice]
        var tones: [Choice]
        var beams: [Choice]
        var shapes: [Choice]
        var moments: [Choice]
    }

    private struct ConeRow: Encodable {
        var height: Double
        var lux: Double
        var beam: Double
        var field: Double
    }

    private struct Preview: Encodable {
        var curve: Photometry.Curve
        var beam: Double
        var field: Double
        var peak: Double
        var swatch: String
        var efficacy: Double
        var cone: [ConeRow]
        /// The library file it follows is not here
        var missing: Bool
    }

    private struct LampOut: Encodable {
        var id: UUID
        var level: Double
        var problem: String?
        var title: String?
        var fix: String?
        var switches: [UUID]
        var gang: Int
        var spec: LightSpec
        var swatch: String
        /// Where it is worked from, in words
        var from: String
    }

    private struct SwitchOut: Encodable {
        var id: UUID
        var gangs: [[UUID]]
        var problem: String?
        var title: String?
        var fix: String?
        var partners: [UUID]
        /// Lamps given to each button that its runs do not reach yet
        var waiting: [[UUID]]
    }

    /// Lamps to give to a button, or to take off every switch ("none"), or to leave to the runs ("auto")
    private struct LinkIn: Decodable {
        var lamps: [UUID]
        var to: String
        var gang: Int?

        var change: LampLinks.Change {
            let choice: LampChoice
            if to == "none" { choice = .noSwitch } else if let id = UUID(uuidString: to) { choice = .button(id, gang) } else { choice = .automatic }
            return LampLinks.Change(lamps: lamps, choice: choice)
        }
    }

    private struct LinksIn: Decodable { var changes: [LinkIn] }

    private static func registerLinks(_ t: inout [String: Handler]) {
        t["links.set"] = { data in
            let changes = try decode(LinksIn.self, data).changes.map(\.change)
            Session.design = LampLinks.apply(changes, to: Session.design, plan: Session.plan, wiring: Session.settings.wiring)
            return try designChanged(Nothing())
        }
        t["links.spread"] = { data in
            Session.design = LampLinks.spread(try decode(ItemIn.self, data).id, in: Session.design, plan: Session.plan, wiring: Session.settings.wiring)
            return try designChanged(Nothing())
        }
        t["links.automatic"] = { data in
            Session.design = LampLinks.automatic(try decode(ItemIn.self, data).id, in: Session.design, plan: Session.plan, wiring: Session.settings.wiring)
            return try designChanged(Nothing())
        }
        t["links.reset"] = { data in
            var item = try Session.item(decode(ItemIn.self, data).id)
            item.resetLight()
            Session.design.put(item)
            return try designChanged(Nothing())
        }
    }

    private struct CircuitsOut: Encodable {
        var lamps: [LampOut]
        var switches: [SwitchOut]
    }

    private static func choices(_ list: [LightPreset]) -> [Choice] {
        list.map { Choice(id: $0.id, title: $0.title, value: $0.value, second: $0.second) }
    }

    /// Full width of a circle lit at a distance, by an angle
    private static func width(_ angle: Double, _ height: Double) -> Double {
        angle >= 170 ? 0 : 2 * height * tan(angle / 2 * Double.pi / 180)
    }

    private static func registerLamps(_ t: inout [String: Handler]) {
        t["light.choices"] = { _ in
            try json(Choices(bulbs: choices(LightPreset.bulbs), tones: choices(LightPreset.tones), beams: choices(LightPreset.beams),
                             shapes: LightShape.allCases.map { Choice(id: $0.rawValue, title: $0.title, value: 0, second: 0) },
                             moments: DayLight.moments.map { Choice(id: $0.id, title: $0.title, value: $0.hour, second: 0) }))
        }
        t["light.spec"] = { data in
            let item = try Session.item(decode(ItemIn.self, data).id)
            return try json(item.lightSpec)
        }
        t["light.standard"] = { data in
            let item = try Session.item(decode(ItemIn.self, data).id)
            return try json(LightSpec.standard(item.typeId, size: item.resolvedSize))
        }
        t["light.follow"] = { data in
            var spec = try decode(SpecIn.self, data).spec
            guard let p = Session.photometry[argument] ?? BuiltInLights.photometry(argument) else { throw Refusal(tr("This file is no longer in the library", "هذا الملف لم يعد في المكتبة")) }
            spec.follow(p, file: argument)
            return try json(spec)
        }
        t["light.preview"] = { data in
            let spec = try decode(SpecIn.self, data).spec
            let p = LightBaker.photometry(spec, Session.photometry)
            let scale = spec.lumens * spec.maintenance / max(p.lumens, 1e-9)
            var curve = p.curve
            curve.c0 = curve.c0.map { $0 * scale }
            curve.c180 = curve.c180.map { $0 * scale }
            curve.c90 = curve.c90.map { $0 * scale }
            curve.c270 = curve.c270.map { $0 * scale }
            curve.peak *= scale
            let beam = p.beam, field = p.field, ahead = p.mean(gamma: 0) * scale
            let cone = [1.0, 1.5, 2.0, 2.5, 3.0].map { h in
                ConeRow(height: h, lux: ahead / (h * h), beam: width(beam, h), field: width(field, h))
            }
            var missing = false
            if let file = spec.ies { missing = Session.photometry[file] == nil && BuiltInLights.entry(file) == nil }
            return try json(Preview(curve: curve, beam: beam, field: field, peak: p.peak * scale, swatch: spec.swatch, efficacy: spec.efficacy, cone: cone, missing: missing))
        }
        t["lighting.circuits"] = { data in
            let state = try decode(StateIn.self, data).now
            let circuits = LightingCircuits.build(Session.design)
            let lamps = circuits.lamps.map { lamp -> LampOut in
                let spec = Session.design.item(lamp.id)?.lightSpec ?? LightSpec()
                return LampOut(id: lamp.id, level: state.level(of: lamp, in: Session.design), problem: lamp.problem?.rawValue, title: lamp.problem?.title,
                               fix: lamp.problem?.fix, switches: lamp.switches, gang: lamp.gang, spec: spec, swatch: spec.swatch,
                               from: LampLinks.caption(lamp.id, circuits, Session.design))
            }
            let switches = circuits.switches.map { s in
                SwitchOut(id: s.id, gangs: s.gangs, problem: s.problem?.rawValue, title: s.problem?.title, fix: s.problem?.fix, partners: s.partners, waiting: s.waiting)
            }
            return try json(CircuitsOut(lamps: lamps, switches: switches))
        }
    }

    // MARK: - The scene

    private struct StartOut: Encodable {
        var points: Int
        var progress: Double
        /// The model is the one the page already has
        var same: Bool
    }

    private struct Progress: Encodable { var progress: Double }

    private struct DayOut: Encodable {
        var share: Double
        var background: String
        var sun: Vec3?
    }

    private static func lightBaker() throws -> LightBaker {
        guard let b = Session.baker else { throw Refusal(tr("Open the lighting view again", "افتح عرض الإضاءة من جديد")) }
        return b
    }

    private static func day(_ state: LightingState) -> DayLight {
        DayLight.at(hour: state.hour, amount: state.daylight, north: Session.plan.north?.unit)
    }

    private static func registerLightScene(_ t: inout [String: Handler]) {
        t["lighting.start"] = { data in
            let q = try decode(StateIn.self, data)
            let b = LightBaker(plan: Session.plan, design: Session.design, photometry: Session.photometry,
                               points: min(max(q.points ?? 90_000, 4_000), 250_000), reuse: Session.baker)
            b.setSun(day(q.now).sun)
            Session.baker = b
            return try json(StartOut(points: b.mesh.count, progress: b.progress, same: b.sameMesh))
        }
        t["lighting.step"] = { data in
            let q = try decode(StateIn.self, data)
            return try json(Progress(progress: lightBaker().step(seconds: min(max(q.ms ?? 20, 2), 500) / 1000)))
        }
        t["lighting.glb"] = { _ in .bytes(try lightBaker().mesh.model.glb()) }
        // Red, green and blue (lux) at each point of the model: plain 32-bit numbers
        t["lighting.colors"] = { data in
            let state = try decode(StateIn.self, data).now
            let b = try lightBaker()
            b.setSun(day(state).sun)
            let colors = b.colors(state, design: Session.design)
            return .bytes(colors.withUnsafeBytes { Data($0) })
        }
        t["lighting.beams"] = { _ in try json(lightBaker().beams) }
        t["lighting.day"] = { data in
            let d = day(try decode(StateIn.self, data).now)
            return try json(DayOut(share: d.share, background: d.background.hex, sun: d.sun))
        }
        t["lighting.report"] = { data in
            try json(lightBaker().report(try decode(StateIn.self, data).now, design: Session.design))
        }
    }
}
