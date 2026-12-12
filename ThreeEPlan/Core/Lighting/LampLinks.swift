import Foundation

/// Which switch works a lamp, as the user chose it
enum LampChoice: Equatable {
    /// The switch its wires come from
    case automatic
    /// None
    case noSwitch
    /// This switch, and this button of it (nothing: the buttons share their lamps out by themselves)
    case button(UUID, Int?)
}

extension LightSpec {
    var choice: LampChoice {
        get {
            if noSwitch == true { return .noSwitch }
            guard let id = switchId else { return .automatic }
            return .button(id, gang)
        }
        set {
            switchId = nil
            gang = nil
            noSwitch = nil
            switch newValue {
            case .automatic: break
            case .noSwitch: noSwitch = true
            case .button(let id, let button):
                switchId = id
                gang = button
            }
        }
    }
}

extension PlanItem {
    /// The usual light of its type again; the switch that works it stays
    mutating func resetLight() {
        let choice = lightSpec.choice
        light = nil
        guard choice != .automatic else { return }
        var spec = lightSpec
        spec.choice = choice
        light = spec
    }
}

/// Giving lamps to the buttons of switches, from the switch's side or from the lamp's.
enum LampLinks {
    struct Change: Equatable {
        var lamps: [UUID]
        var choice: LampChoice
    }

    /// Makes the changes. Every other lamp of the switches concerned stays on the button it is on now, and runs the app
    /// laid follow.
    static func apply(_ changes: [Change], to design: TradeDesign, plan: FloorPlanData, wiring: WiringSettings) -> TradeDesign {
        var moved: [UUID: LampChoice] = [:]
        for c in changes {
            if case .button(let id, _) = c.choice, design.item(id)?.isLightSwitch != true { continue }
            for id in c.lamps where design.item(id)?.isLamp == true { moved[id] = c.choice }
        }
        guard !moved.isEmpty else { return design }
        let before = LightingCircuits.build(design)
        // The switches they leave and those they go to
        var touched: Set<UUID> = []
        for (id, choice) in moved {
            touched.formUnion(before.lamp(id)?.switches ?? [])
            if case .button(let sw, _) = choice {
                touched.insert(sw)
                touched.formUnion(before.lightSwitch(sw)?.partners ?? [])
            }
        }
        var out = design
        for s in before.switches where touched.contains(s.id) && s.gangs.count > 1 {
            for g in s.gangs.indices {
                for id in s.lamps(g) where moved[id] == nil { give(id, .button(s.id, g), in: &out) }
            }
        }
        for (id, choice) in moved { give(id, choice, in: &out) }
        guard out != design else { return design }
        return RoutePlanner.relink(plan, design: out, switches: touched, lamps: Set(moved.keys), settings: wiring)
    }

    /// Puts a lamp on a button, or takes it off when it is on it already
    static func toggle(_ lamp: UUID, on sw: UUID, _ gang: Int, in design: TradeDesign, plan: FloorPlanData, wiring: WiringSettings) -> TradeDesign {
        let isOn = LightingCircuits.build(design).lightSwitch(sw)?.lamps(gang).contains(lamp) ?? false
        return apply([Change(lamps: [lamp], choice: isOn ? .noSwitch : .button(sw, gang))], to: design, plan: plan, wiring: wiring)
    }

    /// Shares the lamps of a switch, and those of its room that no switch works, out over its buttons
    static func spread(_ sw: UUID, in design: TradeDesign, plan: FloorPlanData, wiring: WiringSettings) -> TradeDesign {
        guard let item = design.item(sw), item.isLightSwitch else { return design }
        let circuits = LightingCircuits.build(design)
        var lamps = circuits.lightSwitch(sw)?.allLamps ?? []
        let place = room(of: item, in: plan)
        for info in circuits.lamps where info.switches.isEmpty && place != nil {
            if let lamp = design.item(info.id), room(of: lamp, in: plan) == place { lamps.append(info.id) }
        }
        let lists = shares(lamps.compactMap { design.item($0) }, of: item)
        return apply(lists.enumerated().map { Change(lamps: $1, choice: .button(sw, $0)) }, to: design, plan: plan, wiring: wiring)
    }

    /// Back to the switch the wires come from
    static func automatic(_ sw: UUID, in design: TradeDesign, plan: FloorPlanData, wiring: WiringSettings) -> TradeDesign {
        let lamps = design.items.filter { $0.isLamp && $0.light?.switchId == sw }.map(\.id)
        return apply([Change(lamps: lamps, choice: .automatic)], to: design, plan: plan, wiring: wiring)
    }

    /// A kind of lamp to each button, the kinds with most lamps taking the buttons left; nearest the switch first
    static func shares(_ lamps: [PlanItem], of sw: PlanItem) -> [[UUID]] {
        let count = sw.gangCount
        func far(_ i: PlanItem) -> Double { (i.position.xy - sw.position.xy).length }
        let near = lamps.sorted { a, b in abs(far(a) - far(b)) > 0.001 ? far(a) < far(b) : a.code < b.code }
        var kinds: [(type: String, lamps: [UUID])] = []
        for lamp in near {
            if let k = kinds.firstIndex(where: { $0.type == lamp.typeId }) { kinds[k].lamps.append(lamp.id) } else { kinds.append((lamp.typeId, [lamp.id])) }
        }
        var buttons = kinds.map { _ in 1 }
        var left = count - kinds.count
        while left > 0 {
            let open = kinds.indices.filter { kinds[$0].lamps.count > buttons[$0] }
            guard let k = open.max(by: { Double(kinds[$0].lamps.count) / Double(buttons[$0]) < Double(kinds[$1].lamps.count) / Double(buttons[$1]) }) else { break }
            buttons[k] += 1
            left -= 1
        }
        var out: [[UUID]] = Array(repeating: [], count: count)
        var first = 0
        for (k, kind) in kinds.enumerated() {
            for (n, id) in kind.lamps.enumerated() { out[min(first + n * buttons[k] / kind.lamps.count, count - 1)].append(id) }
            first += buttons[k]
        }
        return out
    }

    // MARK: - Words

    static func buttonName(_ gang: Int) -> String { tr("Button \(gang + 1)", "الزر \(gang + 1)") }

    /// Where a lamp is worked from, in a few words
    static func caption(_ lamp: UUID, _ circuits: LightingCircuits, _ design: TradeDesign) -> String {
        guard let info = circuits.lamp(lamp) else { return "" }
        if info.problem == .unlinked { return tr("No switch", "بدون مفتاح") }
        guard let main = info.switches.first else { return tr("Automatic: the nearest switch once the runs are laid", "تلقائي: أقرب مفتاح عند مدّ الخطوط") }
        let codes = info.switches.compactMap { design.item($0)?.code }.joined(separator: " + ")
        return (design.item(main)?.gangCount ?? 1) > 1 ? codes + " · " + buttonName(info.gang) : codes
    }

    /// The lamps of a button, by their codes
    static func codes(_ lamps: [UUID], _ design: TradeDesign) -> String {
        lamps.isEmpty ? tr("no lamps", "بدون لمبات") : lamps.compactMap { design.item($0)?.code }.joined(separator: tr(", ", "، "))
    }

    static func room(of item: PlanItem, in plan: FloorPlanData) -> String? {
        if let id = item.roomId, plan.room(id) != nil { return id }
        return plan.rooms.first { Geo.pointInPolygon(item.position.xy, $0.floorPolygon) }?.id
    }

    // MARK: -

    private static func give(_ id: UUID, _ choice: LampChoice, in design: inout TradeDesign) {
        guard var item = design.item(id) else { return }
        var choice = choice
        if case .button(let sw, _) = choice, (design.item(sw)?.gangCount ?? 1) < 2 { choice = .button(sw, nil) }
        var spec = item.lightSpec
        guard spec.choice != choice else { return }
        spec.choice = choice
        item.light = choice == .automatic && spec == LightSpec.standard(item.typeId, size: item.resolvedSize) ? nil : spec
        design.put(item)
    }
}
