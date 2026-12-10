import FoundationEssentials
import WASILibc

/// The project open in the page and the settings. The page keeps its own copy and sends edits back with "set".
enum Session {
    nonisolated(unsafe) static var project = Project(id: UUID(), name: "", createdAt: Date(), updatedAt: Date(), plan: emptyPlan(""))
    nonisolated(unsafe) static var settings = TradeSettings()
    /// A placement waiting for the answer to a rule question
    nonisolated(unsafe) static var pending: (draft: PlacementDraft, question: PlacementQuestion)?
    /// Files being collected for a package, or read from one
    nonisolated(unsafe) static var files: [ZipArchive.Entry] = []
    nonisolated(unsafe) static var drawing: CADDrawing?

    static var plan: FloorPlanData {
        get { project.plan }
        set { project.plan = newValue }
    }
    static var design: TradeDesign {
        get { project.design }
        set { project.design = newValue }
    }

    static var stamp: ExportStamp { ExportStamp(projectName: project.name, projectCreatedAt: project.createdAt) }

    /// The plan as exported: carrying the saved project name
    static var exportPlan: FloorPlanData {
        var p = plan
        p.meta.projectName = project.name
        return p
    }

    static func emptyPlan(_ name: String) -> FloorPlanData {
        FloorPlanData(schemaVersion: 1, meta: .make(projectName: name), rooms: [], walls: [], openings: [], fixtures: [], annotations: [])
    }

    static func wall(_ id: String) throws -> FloorPlanData.Wall {
        guard let w = plan.wall(id) else { throw WallEditError.wallMissing }
        return w
    }

    static func item(_ id: UUID) throws -> PlanItem {
        guard let i = design.item(id) else { throw Refusal(tr("This element no longer exists.", "هذا العنصر لم يعد موجودًا.")) }
        return i
    }
}

/// What changed, for the page to take over, with the call's own result
struct Changed<R: Encodable>: Encodable {
    var plan: FloorPlanData?
    var design: TradeDesign?
    var result: R?
}

struct Nothing: Codable {}

/// `.json` answers carrying the design, the plan or both
extension Bridge {
    static func designChanged<R: Encodable>(_ result: R) throws -> Answer {
        try json(Changed(plan: nil, design: Session.design, result: result))
    }

    static func allChanged<R: Encodable>(_ result: R) throws -> Answer {
        try json(Changed(plan: Session.plan, design: Session.design, result: result))
    }

    static func take(_ edited: WallEdit.Edited) {
        Session.plan = edited.plan
        Session.design = edited.design
    }
}

// MARK: - Shapes

/// A drawing shape as a short JSON array: ["l",x,y,x,y], ["p",closed,filled,x,y…], ["c",x,y,r,filled],
/// ["a",x,y,r,start,end], ["t",text,x,y,height,angle,align]
struct ShapeJSON: Encodable {
    let shape: DrawingShape

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        func n(_ v: Double) throws { try c.encode((v * 10000).rounded() / 10000) }
        switch shape {
        case .line(let a, let b):
            try c.encode("l")
            for v in [a.x, a.y, b.x, b.y] { try n(v) }
        case .polyline(let points, let closed, let filled):
            try c.encode("p")
            try c.encode(closed ? 1 : 0)
            try c.encode(filled ? 1 : 0)
            for p in points { try n(p.x); try n(p.y) }
        case .circle(let p, let radius, let filled):
            try c.encode("c")
            for v in [p.x, p.y, radius] { try n(v) }
            try c.encode(filled ? 1 : 0)
        case .arc(let p, let radius, let start, let end):
            try c.encode("a")
            for v in [p.x, p.y, radius, start, end] { try n(v) }
        case .text(let text, let at, let height, let angle, let align):
            try c.encode("t")
            try c.encode(text)
            for v in [at.x, at.y, height, angle] { try n(v) }
            try c.encode(align == .left ? -1 : align == .right ? 1 : 0)
        }
    }
}

func shapesJSON(_ shapes: [DrawingShape]) -> [ShapeJSON] { shapes.map(ShapeJSON.init) }

extension PlanItem {
    /// The colour it is drawn with: grey-green when existing, otherwise its network's or its trade's
    var drawingColor: DrawingColor {
        if status == .existing { return DrawingColor(0.20, 0.55, 0.30) }
        return layer == .none ? Model3D.color(trade) : (Model3D.color(layer) ?? Model3D.color(trade))
    }
}
