import FoundationEssentials
import WASILibc

extension Bridge {
    static func registerSystem(_ t: inout [String: Handler]) {
        struct Start: Decodable {
            var language: String?
            var minutesFromUTC: Int?
            var appVersion: String?
            var device: String?
            var strings: [String: String]?
        }
        t["init"] = { data in
            let s = try decode(Start.self, data)
            if let v = s.language { WebHost.language = v }
            if let v = s.minutesFromUTC { WebHost.minutesFromUTC = v }
            if let v = s.appVersion { DeviceInfo.appVersion = v }
            if let v = s.device { DeviceInfo.model = v }
            if let v = s.strings { WebHost.strings = v }
            return try json(Nothing())
        }

        // Settings: sets them when given, and answers with the full set (missing values filled in)
        struct SettingsIn: Decodable { var settings: TradeSettings? }
        t["settings"] = { data in
            if let s = try decode(SettingsIn.self, data).settings { Session.settings = s }
            TradeLook.current = Session.settings.look
            return try json(Session.settings)
        }
        t["settings.standard"] = { _ in try json(TradeSettings()) }

        t["catalog"] = { _ in try json(catalog()) }

        // Every element's plan symbol, for the pickers
        t["symbols.all"] = { _ in
            try json(Dictionary(uniqueKeysWithValues: Catalog.items.map { ($0.id, shapesJSON(PlanSymbolLibrary.sample(typeId: $0.id, at: Vec2(0, 0)))) }))
        }

        struct HeightIn: Decodable { var typeId: String; var wallHeight: Double }
        t["settings.height"] = { data in
            let q = try decode(HeightIn.self, data)
            return try json(["height": Session.settings.defaultHeight(Catalog.item(q.typeId), wallHeight: q.wallHeight)])
        }
    }

    // MARK: - The catalog in the current language

    struct Named: Encodable {
        var id: String
        var title: String
        var icon: String?
        var color: String?
        var trade: String?
        var group: String?
        var code: String?
        var mount: String?
        var layer: String?
        var family: String?
        var rule: String?
        var height: Double?
        var size: Vec3?
        var isSource: Bool?
        var surface: String?
        var layers: [String]?
        var conduit: Int?
        var conductors: [Conductor]?
        var underFloor: Bool?
        var placesItems: Bool?
        var scaled: Bool?
        var body: String?
    }

    struct CatalogOut: Encodable {
        var trades: [Named]
        var layers: [Named]
        var groups: [Named]
        var items: [Named]
        var finishes: [Named]
        var surfaces: [Named]
        var statuses: [Named]
        var kinds: [Named]
        var wireColors: [Named]
        var roles: [Named]
        var doorRules: [Named]
        var socketActions: [Named]
        var planLayers: [LayerOut]
        var layer3DRoles: [Named]
    }

    struct LayerOut: Encodable {
        var id: String
        var title: String
        var section: String
        var color: String
        var aci: Int
        var lineWeight: Int
        var fill: Double
        var trade: String?

        init(_ l: DrawingLayer) {
            id = l.id
            title = l.title
            section = l.section
            color = l.color.hex
            aci = l.aci
            lineWeight = l.lineWeight
            fill = l.fill
            trade = l.trade?.rawValue
        }
    }

    static func catalog() -> CatalogOut {
        CatalogOut(
            trades: Trade.allCases.map { t in
                Named(id: t.rawValue, title: t.title, icon: t.icon, color: Model3D.color(t).hex,
                      layers: SystemLayer.routable(for: t).map(\.rawValue), placesItems: t.placesItems)
            },
            layers: SystemLayer.allCases.map { l in
                Named(id: l.rawValue, title: l.title, color: Model3D.color(l)?.hex, trade: l.trade?.rawValue)
            },
            groups: Catalog.groups.map { Named(id: $0.id, title: $0.title, icon: $0.icon, trade: $0.trade.rawValue) },
            items: Catalog.items.map { i in
                Named(id: i.id, title: i.title, icon: i.icon, trade: i.trade.rawValue, group: i.group, code: i.code,
                      mount: i.mount.rawValue, layer: i.layer.rawValue, family: i.family.rawValue, rule: i.rule.rawValue,
                      height: i.height, size: i.size, isSource: i.isSource, scaled: PlanSymbolLibrary.isToScale(i.id),
                      body: ItemShapes.standardBody(i.id).hex)
            },
            finishes: Catalog.finishes.map { Named(id: $0.id, title: $0.title, surface: $0.surface.rawValue) },
            surfaces: SurfaceKind.allCases.map { Named(id: $0.rawValue, title: $0.title) },
            statuses: ItemStatus.allCases.map { Named(id: $0.rawValue, title: $0.title) },
            kinds: CircuitKind.allCases.map { k in
                Named(id: k.rawValue, title: k.title, icon: k.icon, trade: k.trade?.rawValue,
                      conduit: WiringSettings.standardConduit(k), conductors: WiringSettings.standardConductors(k), underFloor: k == .drain)
            },
            wireColors: WireColor.allCases.map { Named(id: $0.rawValue, title: $0.title, color: $0.drawingColor.hex) },
            roles: ConductorRole.allCases.map { Named(id: $0.rawValue, title: $0.title) },
            doorRules: DoorRuleMode.allCases.map { Named(id: $0.rawValue, title: $0.title) },
            socketActions: SocketNearSwitchAction.allCases.map { Named(id: $0.rawValue, title: $0.title) },
            planLayers: PlanLayers.all.map(LayerOut.init),
            layer3DRoles: Layer3D.Role.allCases.map { Named(id: $0.rawValue, title: $0.title) })
    }
}
