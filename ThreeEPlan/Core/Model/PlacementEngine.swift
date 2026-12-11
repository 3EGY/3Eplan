import Foundation

/// A question the rules need answered before a proposed element is placed.
enum PlacementQuestion: Equatable {
    /// A switch was tapped close to a door: snap it to the configured distance on the handle side?
    case nearDoor(openingId: String, distance: Double, snappedOffset: Double)
    /// A socket was tapped at a switch: shift it beside the switch or drop it below?
    case socketNearSwitch(switchId: UUID, distance: Double)
}

enum PlacementError: Error, Equatable {
    case insideOpening(String)
    case wallMissing
    case noRoom

    var message: String {
        switch self {
        case .insideOpening(let name):
            return tr("This position is inside \(name). Tap another point on the wall.",
                      "هذا الموضع داخل \(name). اختر نقطة أخرى على الحائط.")
        case .wallMissing:
            return tr("The wall was not found.", "لم يتم العثور على الحائط.")
        case .noRoom:
            return tr("There is no room beside it on this wall.", "لا توجد مساحة بجانبه على هذا الحائط.")
        }
    }
}

/// An element being placed on a wall; the rules adjust it step by step.
struct PlacementDraft: Equatable {
    var typeId: String
    var status: ItemStatus
    var wallId: String
    /// Distance along the wall from its start to the element centre (metres)
    var offset: Double
    /// Centre height above the floor (metres)
    var height: Double
    var tapOffset: Double
    var autoAdjusted = false
    var groupWith: UUID?
    /// Short descriptions of what the rules did, shown to the user
    var notes: [String] = []
    var source = "wall"
}

/// Placement rules ported from 3EQTO and extended: standard heights, the door rule on the handle side,
/// the socket-near-switch choice, keeping clear of openings and grouping elements on one plate.
enum PlacementEngine {
    // MARK: - Wall geometry

    static func wallLength(_ wall: FloorPlanData.Wall) -> Double { (wall.end - wall.start).length }

    static func offset(of p: Vec2, on wall: FloorPlanData.Wall) -> Double { (p - wall.start).dot(wall.direction) }

    static func point(on wall: FloorPlanData.Wall, offset: Double) -> Vec2 { wall.start + wall.direction * offset }

    /// +1 when moving to the right (standing in the room facing the wall) increases the offset, otherwise -1.
    static func rightSign(_ wall: FloorPlanData.Wall) -> Double {
        wall.direction.dot(wall.leftDirection) > 0 ? -1 : 1
    }

    static func clampOffset(_ offset: Double, wall: FloorPlanData.Wall, halfWidth: Double) -> Double {
        let length = wallLength(wall)
        let half = min(halfWidth, length / 2)
        return min(max(offset, half), length - half)
    }

    static func roomId(for wall: FloorPlanData.Wall) -> String? { wall.roomIds.first }

    static func roomId(at p: Vec2, plan: FloorPlanData) -> String? {
        plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.id
    }

    static func ceilingHeight(at p: Vec2, plan: FloorPlanData) -> Double {
        plan.rooms.first { Geo.pointInPolygon(p, $0.floorPolygon) }?.height ?? plan.maxHeight
    }

    // MARK: - Doors

    /// Nearest door on the wall and the distance from `offset` to its closest edge (0 when inside the door).
    static func nearestDoor(offset: Double, wall: FloorPlanData.Wall, plan: FloorPlanData) -> (door: FloorPlanData.Opening, distance: Double)? {
        plan.openings(on: wall.id).filter { $0.kind == .door || $0.kind == .opening }.map { door -> (FloorPlanData.Opening, Double) in
            let lo = door.centerOffset - door.width / 2, hi = door.centerOffset + door.width / 2
            let d = offset < lo ? lo - offset : (offset > hi ? offset - hi : 0)
            return (door, d)
        }.min { $0.1 < $1.1 }.map { (door: $0.0, distance: $0.1) }
    }

    /// Switch centre beside a door: on the handle side (opposite the hinge) when the hinge is known,
    /// otherwise on the side that was tapped. Falls back to the other side when the wall is too short.
    static func switchOffset(nearDoor door: FloorPlanData.Opening, wall: FloorPlanData.Wall, tapOffset: Double,
                             halfWidth: Double, settings: TradeSettings) -> Double {
        let lo = door.centerOffset - door.width / 2 - settings.electrical.doorOffset
        let hi = door.centerOffset + door.width / 2 + settings.electrical.doorOffset
        var preferHigh = tapOffset >= door.centerOffset
        if let hinge = door.hinge, door.style == nil || door.style == .swingDoor {
            // Hinge on the right means the handle is on the left, and vice versa.
            let handleIsRight = hinge == .left
            preferHigh = (handleIsRight ? rightSign(wall) : -rightSign(wall)) > 0
        }
        let length = wallLength(wall)
        let fits: (Double) -> Bool = { $0 - halfWidth >= 0 && $0 + halfWidth <= length }
        let first = preferHigh ? hi : lo, second = preferHigh ? lo : hi
        if fits(first) { return first }
        if fits(second) { return second }
        return clampOffset(first, wall: wall, halfWidth: halfWidth)
    }

    // MARK: - Openings

    static func opening(containing offset: Double, height: Double, halfWidth: Double, wall: FloorPlanData.Wall,
                        plan: FloorPlanData) -> FloorPlanData.Opening? {
        plan.openings(on: wall.id).first { o in
            abs(offset - o.centerOffset) < o.width / 2 + halfWidth - 0.005
                && height > o.sillHeight - 0.02 && height < o.sillHeight + o.height + 0.02
        }
    }

    // MARK: - Placement steps

    /// Step 1: start a placement at a tapped point. Proposed elements get their standard height;
    /// existing elements keep the tapped height when one is known (wall elevation, camera).
    static func begin(typeId: String, status: ItemStatus, wall: FloorPlanData.Wall, tapOffset: Double, tapHeight: Double?,
                      design: TradeDesign, plan: FloorPlanData, settings: TradeSettings,
                      source: String = "wall") -> (PlacementDraft, PlacementQuestion?) {
        let item = Catalog.item(typeId)
        let standard = settings.defaultHeight(item, wallHeight: wall.height)
        let half = item.size.x / 2
        var draft = PlacementDraft(typeId: typeId, status: status, wallId: wall.id,
                                   offset: clampOffset(tapOffset, wall: wall, halfWidth: half),
                                   height: standard, tapOffset: tapOffset, source: source)
        if status == .existing {
            if let tapHeight { draft.height = min(max(tapHeight, 0), wall.height) }
            return (draft, nil)
        }
        if tapHeight == nil || abs((tapHeight ?? standard) - standard) > 0.005 {
            draft.notes.append(tr("height \(Units.cm(standard)) cm", "الارتفاع \(Units.cm(standard)) سم"))
            draft.autoAdjusted = true
        }
        if item.family == .switchFamily, let near = nearestDoor(offset: tapOffset, wall: wall, plan: plan),
           near.distance <= settings.electrical.doorRuleRange {
            let snapped = switchOffset(nearDoor: near.door, wall: wall, tapOffset: tapOffset, halfWidth: half, settings: settings)
            switch settings.electrical.doorRule {
            case .always:
                draft = applyDoorSnap(draft, snapped: snapped, settings: settings)
            case .never:
                break
            case .ask:
                return (draft, .nearDoor(openingId: near.door.id, distance: near.distance, snappedOffset: snapped))
            }
        }
        return socketCheck(draft, wall: wall, design: design, settings: settings)
    }

    /// Step 2 (after a door question).
    static func answerDoor(_ draft: PlacementDraft, snap: Bool, question: PlacementQuestion, wall: FloorPlanData.Wall,
                           design: TradeDesign, settings: TradeSettings) -> (PlacementDraft, PlacementQuestion?) {
        var d = draft
        if snap, case .nearDoor(_, _, let snapped) = question { d = applyDoorSnap(d, snapped: snapped, settings: settings) }
        return socketCheck(d, wall: wall, design: design, settings: settings)
    }

    private static func applyDoorSnap(_ draft: PlacementDraft, snapped: Double, settings: TradeSettings) -> PlacementDraft {
        var d = draft
        d.offset = snapped
        d.autoAdjusted = true
        d.notes.append(tr("\(Units.cm(settings.electrical.doorOffset)) cm from the door", "\(Units.cm(settings.electrical.doorOffset)) سم من الباب"))
        return d
    }

    private static func socketCheck(_ draft: PlacementDraft, wall: FloorPlanData.Wall, design: TradeDesign,
                                    settings: TradeSettings) -> (PlacementDraft, PlacementQuestion?) {
        let item = Catalog.item(draft.typeId)
        guard draft.status == .proposed, item.family == .socketFamily,
              let sw = nearestSwitch(offset: draft.offset, wall: wall, design: design),
              sw.distance <= settings.electrical.socketNearSwitchRange else { return (draft, nil) }
        let action = settings.electrical.socketNearSwitch
        if action == .ask { return (draft, .socketNearSwitch(switchId: sw.item.id, distance: sw.distance)) }
        return (answerSocket(draft, action: action, switchItem: sw.item, wall: wall, settings: settings), nil)
    }

    static func nearestSwitch(offset: Double, wall: FloorPlanData.Wall, design: TradeDesign) -> (item: PlanItem, distance: Double)? {
        design.items(onWall: wall.id).filter { $0.catalog.family == .switchFamily }
            .map { ($0, abs(Self.offset(of: $0.position.xy, on: wall) - offset)) }
            .min { $0.1 < $1.1 }.map { (item: $0.0, distance: $0.1) }
    }

    /// Step 3 (after a socket question): shift beside the switch, drop it below, or keep it.
    static func answerSocket(_ draft: PlacementDraft, action: SocketNearSwitchAction, switchItem: PlanItem,
                             wall: FloorPlanData.Wall, settings: TradeSettings) -> PlacementDraft {
        var d = draft
        let half = Catalog.item(d.typeId).size.x / 2
        let switchOffset = offset(of: switchItem.position.xy, on: wall)
        let e = settings.electrical
        switch action {
        case .shiftRight, .shiftLeft:
            let sign = (action == .shiftRight ? 1.0 : -1.0) * rightSign(wall)
            d.offset = clampOffset(switchOffset + sign * e.socketShift, wall: wall, halfWidth: half)
            d.height = switchItem.position.z
            d.groupWith = switchItem.id
            d.autoAdjusted = true
            d.notes.append(action == .shiftRight
                           ? tr("beside the switch, \(Units.cm(e.socketShift)) cm right", "بجانب المفتاح \(Units.cm(e.socketShift)) سم يمين")
                           : tr("beside the switch, \(Units.cm(e.socketShift)) cm left", "بجانب المفتاح \(Units.cm(e.socketShift)) سم يسار"))
        case .below:
            d.offset = switchOffset
            d.height = min(e.socketBelowHeight, max(switchItem.position.z - 0.15, 0.1))
            d.autoAdjusted = true
            d.notes.append(tr("below the switch at \(Units.cm(d.height)) cm", "أسفل المفتاح على \(Units.cm(d.height)) سم"))
        case .keep, .ask:
            break
        }
        return d
    }

    /// Last step: validate and build the element.
    static func finalize(_ draft: PlacementDraft, design: TradeDesign, plan: FloorPlanData,
                         settings: TradeSettings) -> Result<PlanItem, PlacementError> {
        guard let wall = plan.wall(draft.wallId) else { return .failure(.wallMissing) }
        let item = Catalog.item(draft.typeId)
        if draft.status == .proposed, settings.electrical.avoidOpenings,
           let o = opening(containing: draft.offset, height: draft.height, halfWidth: item.size.x / 2, wall: wall, plan: plan) {
            return .failure(.insideOpening(o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب")))
        }
        let p = point(on: wall, offset: draft.offset)
        var element = PlanItem(code: design.newCode(for: item.trade), typeId: draft.typeId, status: draft.status,
                               position: Vec3(p.x, p.y, draft.height), wallId: wall.id, roomId: roomId(for: wall),
                               autoAdjusted: draft.autoAdjusted, source: draft.source)
        if let partner = draft.groupWith {
            element.groupId = design.item(partner)?.groupId ?? UUID()
        } else if draft.status == .proposed, let mate = plateMate(for: element, wall: wall, design: design, settings: settings) {
            element.groupId = mate.groupId ?? UUID()
        }
        return .success(element)
    }

    /// An element of the same family close enough to share one plate
    private static func plateMate(for element: PlanItem, wall: FloorPlanData.Wall, design: TradeDesign,
                                  settings: TradeSettings) -> PlanItem? {
        let family = element.catalog.family
        guard family != .other else { return nil }
        let x = offset(of: element.position.xy, on: wall)
        return design.items(onWall: wall.id).first { other in
            other.status == element.status && other.catalog.family == family
                && abs(offset(of: other.position.xy, on: wall) - x) <= settings.electrical.mergeDistance + element.catalog.size.x / 2
                && abs(other.position.z - element.position.z) < 0.08
        }
    }

    /// Applies the group created by a socket shifted beside a switch to the switch as well.
    static func commit(_ element: PlanItem, into design: inout TradeDesign, partner: UUID?) {
        design.put(element)
        guard let group = element.groupId else { return }
        for i in design.items.indices where design.items[i].id == partner && design.items[i].groupId == nil {
            design.items[i].groupId = group
        }
        if partner == nil {
            let x = element.position.xy
            for i in design.items.indices where design.items[i].groupId == nil && design.items[i].id != element.id
                && design.items[i].wallId == element.wallId && design.items[i].catalog.family == element.catalog.family
                && (design.items[i].position.xy - x).length < 0.4 && abs(design.items[i].position.z - element.position.z) < 0.08 {
                design.items[i].groupId = group
                break
            }
        }
    }

    // MARK: - Ceiling and floor elements

    static func makeFreeItem(typeId: String, status: ItemStatus, at p: Vec2, design: TradeDesign, plan: FloorPlanData,
                             source: String = "plan") -> PlanItem {
        let item = Catalog.item(typeId)
        let z = item.mount == .ceiling ? ceilingHeight(at: p, plan: plan) : 0
        return PlanItem(code: design.newCode(for: item.trade), typeId: typeId, status: status, position: Vec3(p.x, p.y, z),
                        roomId: roomId(at: p, plan: plan), rotation: dominantRotation(plan), source: source)
    }

    static func dominantRotation(_ plan: FloorPlanData) -> Double {
        WallCleanup.dominantAngle(plan.walls) * 180 / .pi
    }

    /// Evenly spaced ceiling points for a room: rows × columns cells aligned with the room's main direction,
    /// one point in the centre of each cell, kept only when inside the room outline.
    static func lightGrid(room: FloorPlanData.Room, rows: Int, columns: Int, angle: Double) -> [Vec2] {
        guard room.floorPolygon.count >= 3, rows > 0, columns > 0 else { return [] }
        let c = cos(-angle), s = sin(-angle)
        func rot(_ p: Vec2, _ c: Double, _ s: Double) -> Vec2 { Vec2(p.x * c - p.y * s, p.x * s + p.y * c) }
        let local = room.floorPolygon.map { rot($0, c, s) }
        guard let minX = local.map(\.x).min(), let maxX = local.map(\.x).max(),
              let minY = local.map(\.y).min(), let maxY = local.map(\.y).max() else { return [] }
        var result: [Vec2] = []
        for r in 0..<rows {
            for col in 0..<columns {
                let lx = minX + (maxX - minX) * (Double(col) + 0.5) / Double(columns)
                let ly = minY + (maxY - minY) * (Double(r) + 0.5) / Double(rows)
                let p = rot(Vec2(lx, ly), cos(angle), sin(angle))
                if Geo.pointInPolygon(p, room.floorPolygon) { result.append(p) }
            }
        }
        return result
    }

    /// Moves wall elements back onto their walls after the walls were edited.
    static func reattach(_ design: inout TradeDesign, plan: FloorPlanData) {
        for i in design.items.indices {
            guard let id = design.items[i].wallId, let wall = plan.wall(id) else { continue }
            let half = design.items[i].catalog.size.x / 2
            let x = clampOffset(offset(of: design.items[i].position.xy, on: wall), wall: wall, halfWidth: half)
            let p = point(on: wall, offset: x)
            design.items[i].position.x = p.x
            design.items[i].position.y = p.y
            design.items[i].position.z = min(design.items[i].position.z, wall.height)
        }
    }
}

// MARK: - Copying elements

/// Where copies go: a point along a wall (wall elements) or a point on the plan (floor and ceiling elements).
enum CopyTarget: Equatable {
    case wall(String, at: Double)
    case point(Vec2)
}

extension PlacementEngine {
    /// The element and every element sharing its plate, the element itself first.
    static func plate(of item: PlanItem, in design: TradeDesign) -> [PlanItem] {
        guard let group = item.groupId else { return [item] }
        let mates: [PlanItem] = design.items.filter { (other: PlanItem) -> Bool in
            other.groupId == group && other.id != item.id
        }
        return [item] + mates
    }

    /// Copies an element, with the rest of its plate, to a new place. Wall elements keep their heights and their
    /// order on the plate as seen from inside the room; floor and ceiling elements keep their rotation and size.
    /// Every copy gets a new code. The design changes only when every copy fits.
    static func copy(_ sourceId: UUID, to target: CopyTarget, design: inout TradeDesign, plan: FloorPlanData,
                     settings: TradeSettings) -> Result<[PlanItem], PlacementError> {
        guard let source = design.item(sourceId) else { return .failure(.wallMissing) }
        let members: [PlanItem] = plate(of: source, in: design)
        let newGroup: UUID? = members.count > 1 ? UUID() : nil
        var working: TradeDesign = design
        var copies: [PlanItem] = []

        if source.catalog.mount == .wall {
            guard case .wall(let wallId, at: let at) = target, let dst = plan.wall(wallId) else { return .failure(.wallMissing) }
            let srcWall: FloorPlanData.Wall = source.wallId.flatMap { plan.wall($0) } ?? dst
            let srcSign: Double = rightSign(srcWall)
            let dstSign: Double = rightSign(dst)
            let srcAt: Double = offset(of: source.position.xy, on: srcWall)
            for member in members {
                let memberAt: Double = offset(of: member.position.xy, on: srcWall)
                let rel: Double = (memberAt - srcAt) * srcSign
                let half: Double = member.resolvedSize.x / 2
                let wanted: Double = at + rel * dstSign
                let x: Double = clampOffset(wanted, wall: dst, halfWidth: half)
                let z: Double = min(member.position.z, dst.height)
                if member.status == .proposed, settings.electrical.avoidOpenings,
                   let o = opening(containing: x, height: z, halfWidth: half, wall: dst, plan: plan) {
                    return .failure(.insideOpening(o.kind == .window ? tr("a window", "شباك") : tr("a door", "باب")))
                }
                let p: Vec2 = point(on: dst, offset: x)
                var twin: PlanItem = member
                twin.id = UUID()
                twin.code = working.newCode(for: member.trade)
                twin.position = Vec3(p.x, p.y, z)
                twin.wallId = dst.id
                twin.roomId = roomId(for: dst)
                if twin.roomId != member.roomId { twin.light?.choice = .automatic }
                twin.groupId = newGroup
                twin.autoAdjusted = false
                twin.source = "copy"
                working.put(twin)
                copies.append(twin)
            }
        } else {
            let anchor: Vec2
            switch target {
            case .point(let p):
                anchor = p
            case .wall(let wallId, at: let at):
                guard let w = plan.wall(wallId) else { return .failure(.wallMissing) }
                anchor = point(on: w, offset: at)
            }
            let start: Vec2 = source.position.xy
            let delta: Vec2 = anchor - start
            for member in members {
                let p: Vec2 = member.position.xy + delta
                let onCeiling: Bool = member.catalog.mount == .ceiling
                let z: Double = onCeiling ? ceilingHeight(at: p, plan: plan) : member.position.z
                var twin: PlanItem = member
                twin.id = UUID()
                twin.code = working.newCode(for: member.trade)
                twin.position = Vec3(p.x, p.y, z)
                twin.wallId = nil
                twin.roomId = roomId(at: p, plan: plan)
                // In another room it is worked from there
                if twin.roomId != member.roomId { twin.light?.choice = .automatic }
                twin.groupId = newGroup
                twin.autoAdjusted = false
                twin.source = "copy"
                working.put(twin)
                copies.append(twin)
            }
        }
        design = working
        return .success(copies)
    }

    /// A copy of the element (and its plate) right beside it: on a wall to the right when there is room,
    /// otherwise to the left; on the floor or ceiling one width further along its own direction.
    static func duplicate(_ sourceId: UUID, design: inout TradeDesign, plan: FloorPlanData, settings: TradeSettings,
                          gap: Double = 0.1) -> Result<[PlanItem], PlacementError> {
        guard let source = design.item(sourceId) else { return .failure(.wallMissing) }
        guard source.catalog.mount == .wall else {
            let angle: Double = source.rotation * Double.pi / 180
            let step: Double = source.resolvedSize.x + gap
            let shift: Vec2 = Vec2(cos(angle) * step, sin(angle) * step)
            let target: Vec2 = source.position.xy + shift
            return copy(sourceId, to: .point(target), design: &design, plan: plan, settings: settings)
        }
        guard let wallId = source.wallId, let wall = plan.wall(wallId) else { return .failure(.wallMissing) }
        let members: [PlanItem] = plate(of: source, in: design)
        let sign: Double = rightSign(wall)
        let srcAt: Double = offset(of: source.position.xy, on: wall)
        let length: Double = wallLength(wall)
        // Positions on the plate in "to the right" units, and the plate's extent
        let rels: [Double] = members.map { (m: PlanItem) -> Double in
            let mAt: Double = offset(of: m.position.xy, on: wall)
            return (mAt - srcAt) * sign
        }
        var lo: Double = 0
        var hi: Double = 0
        for (i, m) in members.enumerated() {
            let half: Double = m.resolvedSize.x / 2
            lo = Swift.min(lo, rels[i] - half)
            hi = Swift.max(hi, rels[i] + half)
        }
        let shift: Double = hi - lo + gap
        var lastError: PlacementError = .noRoom
        for side in [1.0, -1.0] {
            let at: Double = srcAt + sign * side * shift
            var fits = true
            for (i, m) in members.enumerated() {
                let half: Double = m.resolvedSize.x / 2
                let x: Double = at + rels[i] * sign
                if x < half - 0.001 || x > length - half + 0.001 { fits = false }
            }
            guard fits else { continue }
            switch copy(sourceId, to: .wall(wall.id, at: at), design: &design, plan: plan, settings: settings) {
            case .success(let made): return .success(made)
            case .failure(let error): lastError = error
            }
        }
        return .failure(lastError)
    }
}
