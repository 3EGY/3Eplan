import Foundation

/// One element of a survey layer
struct SurveyMember: Identifiable, Equatable {
    enum Kind: String { case wall, opening, column, stair, room, note, photo, item, route, object }
    var kind: Kind
    /// The element's own id (a UUID for trade elements and runs)
    var ref: String
    var title: String
    var detail: String
    var id: String { kind.rawValue + ":" + ref }
}

/// A real layer of the project, the same as in the exported DXF and PDF, with what is on it
struct SurveyLayer: Identifiable, Equatable {
    var id: String
    var title: String
    var section: String
    var color: DrawingColor
    var count: Int
    var members: [SurveyMember]
}

extension PlanLayers {
    /// Layers of the project that hold something: the building, then each trade's networks and runs
    static func survey(_ plan: FloorPlanData, _ design: TradeDesign) -> [SurveyLayer] {
        var members: [String: [SurveyMember]] = [:]
        func cm(_ m: Double) -> String { Units.cm(m) }
        let unit = tr("cm", "سم")

        for w in plan.walls {
            members[wall, default: []].append(SurveyMember(kind: .wall, ref: w.id, title: tr("Wall ", "حائط ") + w.id,
                                                          detail: "\(cm(w.length)) × \(cm(w.height)) \(unit)"))
        }
        for o in plan.openings {
            let layer = o.kind == .door ? door : o.kind == .window ? window : opening
            members[layer, default: []].append(SurveyMember(kind: .opening, ref: o.id, title: "\(o.id) · \(Takeoff.styleTitle(o))",
                                                           detail: "\(cm(o.width)) × \(cm(o.height)) \(unit) · \(o.wallId)"))
        }
        for c in plan.columns {
            members[column, default: []].append(SurveyMember(kind: .column, ref: c.id, title: tr("Column ", "عمود ") + c.id,
                                                            detail: "\(cm(c.width)) × \(cm(c.depth)) \(unit)"))
        }
        for s in plan.stairs {
            let way = s.leadsDown ? tr("going down", "ينزل") : tr("going up", "يصعد")
            members[stair, default: []].append(SurveyMember(kind: .stair, ref: s.id, title: tr("Stairs ", "درج ") + s.id,
                                                           detail: tr("\(s.count) steps, ", "\(s.count) درجة، ") + way))
        }
        for r in plan.rooms {
            let area = Units.area(r.area) + " " + tr("m²", "م²")
            let member = SurveyMember(kind: .room, ref: r.id, title: r.name, detail: area)
            members[floor, default: []].append(member)
            members[ceiling, default: []].append(SurveyMember(kind: .room, ref: r.id, title: r.name,
                                                             detail: tr("height ", "ارتفاع ") + cm(r.height) + " " + unit))
            members[roomText, default: []].append(member)
        }
        for a in plan.annotations {
            let what = a.kind == .note ? tr("Note ", "ملاحظة ") : tr("Measurement ", "قياس ")
            let detail = a.kind == .measurement ? cm(a.distance ?? 0) + " " + unit : String(a.text.prefix(40))
            members[note, default: []].append(SurveyMember(kind: .note, ref: a.id, title: what + "\(a.number)", detail: detail))
        }
        for p in plan.sitePhotos {
            members[photo, default: []].append(SurveyMember(kind: .photo, ref: p.id, title: tr("Photo ", "صورة ") + p.id,
                                                           detail: p.roomId.flatMap { plan.room($0)?.name } ?? ""))
        }
        for f in plan.fixtures {
            members[object, default: []].append(SurveyMember(kind: .object, ref: f.id, title: f.name,
                                                            detail: "\(cm(f.size.x)) × \(cm(f.size.y)) \(unit)"))
        }
        for i in design.items {
            members[itemLayerId(i), default: []].append(SurveyMember(kind: .item, ref: i.id.uuidString, title: "\(i.code) · \(i.catalog.title)",
                                                                    detail: i.roomId.flatMap { plan.room($0)?.name } ?? ""))
        }
        for r in design.routes where r.layer.isRoutable {
            let from = design.item(r.startId)?.code ?? "—", to = design.item(r.endId)?.code ?? "—"
            members[routeLayerId(r.layer), default: []].append(SurveyMember(kind: .route, ref: r.id.uuidString, title: r.code,
                                                                           detail: "\(from) – \(to)"))
        }

        // The building's own layers in the drawing's order, with the ones shown only in the app after the floors
        var list: [DrawingLayer] = []
        for l in all {
            list.append(l)
            if l.id == floor {
                list.append(DrawingLayer(id: ceiling, title: tr("Ceilings", "الأسقف"), section: architecture,
                                         color: DrawingColor(0.70, 0.72, 0.75), aci: 9, lineWeight: 13, fill: 0, trade: nil))
            }
            if l.id == note {
                list.append(DrawingLayer(id: photo, title: tr("Photo positions", "أماكن الصور"), section: architecture,
                                         color: DrawingColor(0.90, 0.60, 0.10), aci: 40, lineWeight: 13, fill: 0, trade: nil))
                list.append(DrawingLayer(id: object, title: tr("Scanned objects", "أجسام من المسح"), section: architecture,
                                         color: DrawingColor(0.60, 0.58, 0.50), aci: 43, lineWeight: 13, fill: 0, trade: nil))
            }
        }
        return list.compactMap { (l: DrawingLayer) -> SurveyLayer? in
            if l.id == dimension {
                return plan.walls.isEmpty ? nil : SurveyLayer(id: l.id, title: l.title, section: l.section, color: l.color,
                                                              count: plan.walls.count, members: [])
            }
            guard let m = members[l.id], !m.isEmpty else { return nil }
            return SurveyLayer(id: l.id, title: l.title, section: l.section, color: l.color, count: m.count, members: m)
        }
    }
}
