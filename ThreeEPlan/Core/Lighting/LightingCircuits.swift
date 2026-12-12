import Foundation

/// Which switch works which lamps, worked out from the runs as they are laid: a lamp lights only when a run joins it to
/// a switch (from lamp to lamp too), and that switch is fed, through its room box, from the panel.
struct LightingCircuits: Equatable {
    /// Why a lamp stays dark whatever its switch does
    enum Problem: String, Codable, CaseIterable {
        /// No run joins it to a switch
        case noSwitch
        /// The user took it off every switch
        case unlinked
        /// Its runs do not reach the switch chosen for it
        case otherSwitch
        /// Nothing feeds its switch
        case switchNotFed
        /// Its switch is fed from a box that no run joins to the panel
        case boxNotWired
        /// The project has no panel
        case noPanel
        /// A run on the way carries no live wire
        case wires

        var title: String {
            switch self {
            case .noSwitch: return tr("No run joins it to a switch", "لا يوجد خط ممدود بينها وبين مفتاح")
            case .unlinked: return tr("No switch is chosen for it", "لم يُختر لها مفتاح يشغّلها")
            case .otherSwitch: return tr("Its runs don’t reach the switch chosen for it", "الخط لا يصل إلى المفتاح المختار لها")
            case .switchNotFed: return tr("Its switch is not fed from the room box", "المفتاح غير مغذّى من بواط الغرفة")
            case .boxNotWired: return tr("The room box is not joined to the panel", "بواط الغرفة غير موصل بالطبلون")
            case .noPanel: return tr("The project has no distribution board", "لا توجد لوحة توزيع (طبلون) في المشروع")
            case .wires: return tr("A run on the way has no live wire", "أحد الخطوط لا يحتوي على سلك كهرباء (فاز)")
            }
        }

        var fix: String {
            switch self {
            case .noSwitch: return tr("Place a light switch in the room, then lay the runs", "ضع مفتاح إضاءة في الغرفة ثم مدّ الخطوط")
            case .unlinked: return tr("Choose the switch that works it", "اختر المفتاح الذي يشغّلها")
            case .otherSwitch: return tr("Lay the runs again so they follow the chosen switch", "أعد مدّ الخطوط ليصل الخط إلى المفتاح المختار")
            case .switchNotFed, .boxNotWired: return tr("Lay the runs, or draw the missing one by hand", "مدّ الخطوط تلقائيًا أو ارسم الخط الناقص يدويًا")
            case .noPanel: return tr("Place a distribution board, then lay the runs", "ضع لوحة توزيع ثم مدّ الخطوط")
            case .wires: return tr("Open the run and add its wires", "افتح الخط وأضف أسلاكه")
            }
        }
    }

    struct Lamp: Equatable {
        var id: UUID
        /// More than one for lamps worked from two places
        var switches: [UUID]
        /// Which button of the switch
        var gang: Int
        var problem: Problem?
    }

    struct Switch: Equatable {
        var id: UUID
        /// The lamps of each button
        var gangs: [[UUID]]
        var problem: Problem?
        /// Works its lamps together with others (two-way)
        var partners: [UUID] = []
        /// Lamps given to each button by the user whose runs do not reach it yet
        var waiting: [[UUID]] = []

        /// The lamps of a button, their runs laid or not
        func lamps(_ gang: Int) -> [UUID] {
            (gangs.indices.contains(gang) ? gangs[gang] : []) + (waiting.indices.contains(gang) ? waiting[gang] : [])
        }

        var allLamps: [UUID] { gangs.indices.flatMap { lamps($0) } }
    }

    var lamps: [Lamp] = []
    var switches: [Switch] = []

    func lamp(_ id: UUID) -> Lamp? { lamps.first { $0.id == id } }
    func lightSwitch(_ id: UUID) -> Switch? { switches.first { $0.id == id } }

    /// Name of a button of a switch, for the list of those turned off
    static func key(_ id: UUID, _ gang: Int) -> String { id.uuidString + "/" + String(gang) }

    // MARK: - From the runs

    private struct Edge {
        var other: UUID
        var route: TradeRoute
        var wired: Bool
    }

    static func build(_ design: TradeDesign) -> LightingCircuits {
        var items: [UUID: PlanItem] = [:]
        for i in design.items { items[i.id] = i }
        var edges: [UUID: [Edge]] = [:]
        for r in design.routes where r.layer == .lighting || r.layer == .power {
            guard items[r.startId] != nil, items[r.endId] != nil, r.startId != r.endId else { continue }
            let wired = hasLiveWire(r)
            edges[r.startId, default: []].append(Edge(other: r.endId, route: r, wired: wired))
            edges[r.endId, default: []].append(Edge(other: r.startId, route: r, wired: wired))
        }
        let lampItems = design.items.filter(\.isLamp)
        let switchItems = design.items.filter(\.isLightSwitch)
        let hasPanel = design.items.contains { $0.typeId == "el.db" }

        // What each switch reaches
        var reach: [UUID: [(id: UUID, branch: Int)]] = [:]
        var broken: Set<UUID> = []
        var feed: [UUID: Problem?] = [:]
        for sw in switchItems {
            let good = lampsFrom(sw.id, edges, items, any: false)
            reach[sw.id] = good
            for far in lampsFrom(sw.id, edges, items, any: true) { broken.insert(far.id) }
            feed[sw.id] = .some(feedProblem(sw.id, edges, items, hasPanel: hasPanel))
        }
        // Two-way switches joined to each other work together
        let groups = twoWayGroups(switchItems, edges, items)

        var out = LightingCircuits()
        var lampsOf: [UUID: [(id: UUID, branch: Int)]] = [:]
        for lamp in lampItems {
            if lamp.light?.noSwitch == true {
                out.lamps.append(Lamp(id: lamp.id, switches: [], gang: 0, problem: .unlinked))
                continue
            }
            var found = switchItems.filter { s in reach[s.id]?.contains { $0.id == lamp.id } ?? false }.map(\.id)
            var problem: Problem?
            if let wanted = lamp.light?.switchId, items[wanted]?.isLightSwitch == true {
                let partners = groups[wanted] ?? [wanted]
                if let hit = found.first(where: { partners.contains($0) }) { found = [hit] } else { found = [wanted]; problem = .otherSwitch }
            }
            guard let main = found.first(where: { (feed[$0] ?? nil) == nil }) ?? found.first else {
                out.lamps.append(Lamp(id: lamp.id, switches: [], gang: 0, problem: broken.contains(lamp.id) ? .wires : .noSwitch))
                continue
            }
            let group = groups[main] ?? [main]
            if problem == nil {
                // Any one of the group being fed feeds them all
                let problems = group.map { feed[$0] ?? nil }
                if !problems.contains(where: { $0 == nil }) { problem = problems.first ?? nil }
            }
            let button = problem == .otherSwitch ? min(max(lamp.light?.gang ?? 0, 0), (items[main]?.gangCount ?? 1) - 1) : 0
            out.lamps.append(Lamp(id: lamp.id, switches: group, gang: button, problem: problem))
            if problem != .otherSwitch {
                let branch = reach[main]?.first { $0.id == lamp.id }?.branch ?? 0
                for s in group { lampsOf[s, default: []].append((lamp.id, branch)) }
            }
        }
        for sw in switchItems {
            // In the order the runs reach them
            let order = reach[sw.id]?.map(\.id) ?? []
            let mine = (lampsOf[sw.id] ?? []).sorted { a, b in
                (order.firstIndex(of: a.id) ?? .max) < (order.firstIndex(of: b.id) ?? .max)
            }
            let gangs = split(mine, sw.gangCount, items)
            for (g, list) in gangs.enumerated() {
                for id in list {
                    if let i = out.lamps.firstIndex(where: { $0.id == id }), out.lamps[i].switches.first == sw.id { out.lamps[i].gang = g }
                }
            }
            let partners = (groups[sw.id] ?? []).filter { $0 != sw.id }
            var problem = feed[sw.id] ?? nil
            if problem != nil, partners.contains(where: { (feed[$0] ?? nil) == nil }) { problem = nil }
            let waiting = gangs.indices.map { g in
                out.lamps.filter { $0.problem == .otherSwitch && $0.gang == g && $0.switches.contains(sw.id) }.map(\.id)
            }
            out.switches.append(Switch(id: sw.id, gangs: gangs, problem: problem, partners: partners, waiting: waiting))
        }
        return out
    }

    /// Runs with no wires written are taken as wired (older projects)
    private static func hasLiveWire(_ r: TradeRoute) -> Bool {
        r.conductors.isEmpty || r.conductors.contains { $0.role == .line || $0.role == .switched || $0.role == .traveller }
    }

    /// Lamps on the far side of a switch, nearest along the runs first
    private static func lampsFrom(_ start: UUID, _ edges: [UUID: [Edge]], _ items: [UUID: PlanItem], any: Bool) -> [(id: UUID, branch: Int)] {
        let feeds: Set<CircuitKind> = [.switchFeed, .homeRun, .sockets, .appliance, .applianceFeed]
        var seen: Set<UUID> = [start]
        var queue: [(UUID, Int)] = [(start, -1)]
        var out: [(id: UUID, branch: Int)] = []
        var at = 0, branches = 0
        while at < queue.count {
            let (id, branch) = queue[at]
            at += 1
            for e in edges[id] ?? [] where e.route.layer == .lighting && !feeds.contains(e.route.kind) && (any || e.wired) {
                guard !seen.contains(e.other), let item = items[e.other], item.isLamp || item.typeId == "el.jb" else { continue }
                seen.insert(e.other)
                var mine = branch
                if mine < 0 { mine = branches; branches += 1 }
                if item.isLamp { out.append((e.other, mine)) }
                queue.append((e.other, mine))
            }
        }
        return out
    }

    /// Why no current reaches a switch
    private static func feedProblem(_ start: UUID, _ edges: [UUID: [Edge]], _ items: [UUID: PlanItem], hasPanel: Bool) -> Problem? {
        var seen: Set<UUID> = [start]
        var queue = [start]
        var at = 0
        var left = false
        while at < queue.count {
            let id = queue[at]
            at += 1
            for e in edges[id] ?? [] where e.wired && !seen.contains(e.other) {
                guard let item = items[e.other], !item.isLamp else { continue }
                if item.typeId == "el.db" || item.typeId == "el.meter" { return nil }
                let passes = item.typeId == "el.jb" || item.isLightSwitch || RoutePlanner.generalSockets.contains(item.typeId)
                guard passes else { continue }
                left = true
                seen.insert(e.other)
                queue.append(e.other)
            }
        }
        if !left { return .switchNotFed }
        return hasPanel ? .boxNotWired : .noPanel
    }

    /// Two-way switches with a run between them
    private static func twoWayGroups(_ switches: [PlanItem], _ edges: [UUID: [Edge]], _ items: [UUID: PlanItem]) -> [UUID: [UUID]] {
        var out: [UUID: [UUID]] = [:]
        for sw in switches where sw.typeId == "el.sw2way" && out[sw.id] == nil {
            var group = [sw.id]
            var at = 0
            while at < group.count {
                for e in edges[group[at]] ?? [] where e.wired && e.route.kind != .switchFeed && !group.contains(e.other) {
                    if items[e.other]?.typeId == "el.sw2way" { group.append(e.other) }
                }
                at += 1
            }
            for id in group { out[id] = group }
        }
        return out
    }

    /// Lamps over a switch's buttons: as chosen; else a button for each run leaving it, or for each kind of lamp, or halves
    private static func split(_ lamps: [(id: UUID, branch: Int)], _ count: Int, _ items: [UUID: PlanItem]) -> [[UUID]] {
        guard count > 1 else { return [lamps.map(\.id)] }
        var out: [[UUID]] = Array(repeating: [], count: count)
        var rest: [(id: UUID, branch: Int)] = []
        for lamp in lamps {
            if let g = items[lamp.id]?.light?.gang, g >= 0 { out[min(g, count - 1)].append(lamp.id) } else { rest.append(lamp) }
        }
        var types: [String] = [], branches: [Int] = []
        for lamp in rest {
            let type = items[lamp.id]?.typeId ?? ""
            if !types.contains(type) { types.append(type) }
            if !branches.contains(lamp.branch) { branches.append(lamp.branch) }
        }
        for (k, lamp) in rest.enumerated() {
            let g: Int
            if branches.count > 1 {
                g = branches.firstIndex(of: lamp.branch) ?? 0
            } else if types.count > 1 {
                g = types.firstIndex(of: items[lamp.id]?.typeId ?? "") ?? 0
            } else {
                g = k * count / max(rest.count, 1)
            }
            out[min(g, count - 1)].append(lamp.id)
        }
        return out
    }
}

/// What the lights of a project are doing now: which switches are off, how far dimmers are turned, the time of day.
/// Kept by the app beside the project, not in it.
struct LightingState: Codable, Equatable {
    /// Buttons turned off, by LightingCircuits.key; every other one is on
    var off: Set<String> = []
    /// Dimmers turned down, by the same key, 0…1
    var levels: [String: Double] = [:]
    /// 0…24
    var hour = 21.0
    /// How much the time of day lights the place, 0…1
    var daylight = 1.0
    /// Lamps light only when their runs are laid properly
    var needsRuns = true

    init() {}

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        off = (try? c.decode(Set<String>.self, forKey: .off)) ?? off
        levels = (try? c.decode([String: Double].self, forKey: .levels)) ?? levels
        hour = (try? c.decode(Double.self, forKey: .hour)) ?? hour
        daylight = (try? c.decode(Double.self, forKey: .daylight)) ?? daylight
        needsRuns = (try? c.decode(Bool.self, forKey: .needsRuns)) ?? needsRuns
    }

    /// How strongly a lamp shines now, 0…1
    func level(of lamp: LightingCircuits.Lamp, in design: TradeDesign) -> Double {
        if lamp.problem != nil {
            if needsRuns { return 0 }
            if lamp.switches.isEmpty { return 1 }
        }
        guard !lamp.switches.isEmpty else { return needsRuns ? 0 : 1 }
        // From two places: each switch turns it over
        var on = true
        var level = 1.0
        for id in lamp.switches {
            let key = LightingCircuits.key(id, lamp.gang)
            if off.contains(key) { on.toggle() }
            if design.item(id)?.typeId == "el.swdim", let l = levels[key] { level *= min(max(l, 0), 1) }
        }
        return on ? level : 0
    }
}

extension LightingCircuits {
    /// How strongly each lamp shines now, its own dimming included
    func levels(_ state: LightingState, design: TradeDesign) -> [UUID: Double] {
        var out: [UUID: Double] = [:]
        for lamp in lamps {
            let own = design.item(lamp.id)?.lightSpec.level ?? 1
            out[lamp.id] = state.level(of: lamp, in: design) * min(max(own, 0), 1)
        }
        return out
    }
}
