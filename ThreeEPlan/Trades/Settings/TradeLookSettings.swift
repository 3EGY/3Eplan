import SceneKit
import SwiftUI

/// Settings: how a trade looks on plans and in 3D. The size of its plan symbols, the colour of each network, and per
/// element its size and main colour (with its CAD symbol and a 3D preview).
struct TradeLookSection: View {
    @EnvironmentObject private var store: SettingsStore
    let trade: Trade

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("Plan symbol size", "حجم الرموز في المخطط"))
                    Spacer()
                    Text("\(Int((scale.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: scale, in: 0.5...2.5, step: 0.1)
            }
            ForEach(colorKeys) { entry in
                ColorPicker(entry.title, selection: color(entry.key, standard: entry.standard), supportsOpacity: false)
            }
            NavigationLink {
                TradeElementLookList(trade: trade)
            } label: {
                Label(tr("Element sizes and colours", "مقاسات وألوان العناصر"), systemImage: "cube.transparent")
            }
            if hasCustom {
                Button(tr("Standard look for this trade", "الشكل القياسي لهذا التخصص"), role: .destructive) { resetTrade() }
            }
        } header: {
            Text(tr("Look on plans and in 3D", "الشكل في المخططات والـ 3D"))
        } footer: {
            Text(tr("Plans use CAD symbols (switch lever and ticks, socket half circle, lamp cross, data triangle); furniture and fixtures are drawn to size. The colours are used on plans, in 3D and in the exports.",
                    "المخططات بها رموز أوتوكاد (ذراع المفتاح وعلاماته، نصف دائرة البريزة، علامة × للإضاءة، مثلث الإنترنت)، والأثاث والأدوات الصحية بمقاسها الحقيقي. الألوان تُستخدم في المخطط والـ 3D والملفات المصدّرة."))
        }
    }

    private var scale: Binding<Double> {
        Binding(get: { store.settings.look.scale(for: trade) },
                set: { store.settings.look.symbolScale[trade.rawValue] = abs($0 - 1) < 0.001 ? nil : $0 })
    }

    private struct ColorKey: Identifiable {
        let key: String
        let title: String
        let standard: DrawingColor
        var id: String { key }
    }

    /// The networks of the trade, or the trade itself when it has none
    private var colorKeys: [ColorKey] {
        let layers = SystemLayer.routable(for: trade)
        if layers.isEmpty {
            return [ColorKey(key: trade.rawValue, title: tr("Colour", "اللون"), standard: standardColor(trade.rawValue))]
        }
        return layers.map { ColorKey(key: $0.rawValue, title: $0.title, standard: standardColor($0.rawValue)) }
    }

    private func standardColor(_ key: String) -> DrawingColor {
        var plain = TradeLook()
        swap(&plain, &TradeLook.current)
        defer { swap(&plain, &TradeLook.current) }
        if let layer = SystemLayer(rawValue: key) { return Model3D.color(layer) ?? Model3D.color(trade) }
        return Model3D.color(trade)
    }

    private func color(_ key: String, standard: DrawingColor) -> Binding<Color> {
        Binding(get: { Color(uiColor: (store.settings.look.color(key) ?? standard).ui) },
                set: { store.settings.look.colors[key] = DrawingColor(color: $0)?.hex })
    }

    private var hasCustom: Bool {
        let look = store.settings.look
        let ids = Set(Catalog.items(for: trade).map(\.id))
        return look.symbolScale[trade.rawValue] != nil || colorKeys.contains { look.colors[$0.key] != nil }
            || look.sizes.keys.contains { ids.contains($0) } || look.bodyColors.keys.contains { ids.contains($0) }
    }

    private func resetTrade() {
        let ids = Set(Catalog.items(for: trade).map(\.id))
        store.settings.look.symbolScale[trade.rawValue] = nil
        for k in colorKeys { store.settings.look.colors[k.key] = nil }
        store.settings.look.sizes = store.settings.look.sizes.filter { !ids.contains($0.key) }
        store.settings.look.bodyColors = store.settings.look.bodyColors.filter { !ids.contains($0.key) }
    }
}

/// Every element of a trade with its symbol and size; tap one to change it
struct TradeElementLookList: View {
    @EnvironmentObject private var store: SettingsStore
    let trade: Trade

    var body: some View {
        List {
            ForEach(Catalog.groups(for: trade)) { group in
                Section(group.title) {
                    ForEach(Catalog.items(in: group.id)) { item in
                        NavigationLink {
                            ElementLookEditor(item: item)
                        } label: {
                            HStack(spacing: 12) {
                                SymbolThumbnail(typeId: item.id, color: Color(uiColor: color(item)))
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                    Text(sizeText(item)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                if store.settings.look.size(item.id) != nil || store.settings.look.bodyColors[item.id] != nil {
                                    Spacer()
                                    Image(systemName: "slider.horizontal.3").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(trade.title)
    }

    private func color(_ item: CatalogItem) -> UIColor { item.layer == .none ? item.trade.ink : item.layer.ink }

    private func sizeText(_ item: CatalogItem) -> String {
        let s = store.settings.look.size(item.id) ?? item.size
        return "\(Units.cm(s.x)) × \(Units.cm(s.y)) × \(Units.cm(s.z)) " + tr("cm", "سم")
    }
}

/// One element: width, depth, height and main colour, with its plan symbol and 3D shape
struct ElementLookEditor: View {
    @EnvironmentObject private var store: SettingsStore
    let item: CatalogItem

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    SymbolThumbnail(typeId: item.id, color: Color(uiColor: item.layer == .none ? item.trade.ink : item.layer.ink))
                        .frame(width: 96, height: 96)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10))
                    ElementPreview3D(typeId: item.id, look: store.settings.look)
                        .frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            } footer: {
                Text(tr("Left: the CAD symbol on plans and in PDF/DXF. Right: the 3D shape (turn it with a finger).",
                        "يسار: رمز الأوتوكاد في المخطط وملفات PDF وDXF. يمين: الشكل ثلاثي الأبعاد (حرّكه بإصبعك)."))
            }
            Section {
                CentimeterStepper(title: tr("Width", "العرض"), value: dimension(\.x), range: 0.01...6, step: step)
                CentimeterStepper(title: tr("Depth", "العمق"), value: dimension(\.y), range: 0.005...6, step: step)
                CentimeterStepper(title: tr("Height", "الارتفاع"), value: dimension(\.z), range: 0.005...4, step: step)
                ColorPicker(tr("Main colour in 3D", "اللون الأساسي في الـ 3D"), selection: bodyColor, supportsOpacity: false)
            } header: {
                Text(tr("Size and colour", "المقاس واللون"))
            } footer: {
                Text(tr("Used for new and existing elements of this type, unless the scan measured the element.",
                        "يُستخدم لكل عناصر هذا النوع الجديدة والقائمة، إلا إذا قاس المسح العنصر."))
            }
            if store.settings.look.size(item.id) != nil || store.settings.look.bodyColors[item.id] != nil {
                Section {
                    Button(tr("Standard size and colour", "المقاس واللون القياسيان"), role: .destructive) {
                        store.settings.look.sizes[item.id] = nil
                        store.settings.look.bodyColors[item.id] = nil
                    }
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var step: Double { max(item.size.x, item.size.z) < 0.3 ? 0.01 : 0.05 }

    private var size: Vec3 { store.settings.look.size(item.id) ?? item.size }

    private func dimension(_ key: WritableKeyPath<Vec3, Double>) -> Binding<Double> {
        Binding(get: { size[keyPath: key] }, set: { value in
            var s = size
            s[keyPath: key] = value
            let same = abs(s.x - item.size.x) < 0.0005 && abs(s.y - item.size.y) < 0.0005 && abs(s.z - item.size.z) < 0.0005
            store.settings.look.sizes[item.id] = same ? nil : s
        })
    }

    private var bodyColor: Binding<Color> {
        Binding(get: { Color(uiColor: (store.settings.look.bodyColor(item.id) ?? ItemShapes.standardBody(item.id)).ui) },
                set: { store.settings.look.bodyColors[item.id] = DrawingColor(color: $0)?.hex })
    }
}

/// The CAD symbol of an element type
struct SymbolThumbnail: View {
    let typeId: String
    let color: Color

    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                UIGraphicsPushContext(cg)
                PlanSymbols.drawSample(typeId: typeId, in: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4), ctx: cg,
                                       color: UIColor(color))
                UIGraphicsPopContext()
            }
        }
    }
}

/// The 3D shape of an element type on its own, turned a little so its depth shows
struct ElementPreview3D: UIViewRepresentable {
    let typeId: String
    let look: TradeLook

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor.secondarySystemBackground
        view.autoenablesDefaultLighting = true
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.scene = scene()
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.scene = scene()
    }

    private func scene() -> SCNScene {
        let scene = SCNScene()
        let cat = Catalog.item(typeId)
        let size = look.size(typeId) ?? cat.size
        let z: Double = cat.mount == .wall ? 1.0 : cat.mount == .ceiling ? 2.6 : 0
        let item = PlanItem(code: "", typeId: typeId, position: Vec3(0, 0, z), size: size)
        // Plan (z up) to SceneKit (y up), the element's front toward the camera
        let node = ItemNodes.node(for: item, plan: nil) { p in SCNVector3(Float(p.x), Float(p.z), Float(-p.y)) }
        scene.rootNode.addChildNode(node)
        let (lo, hi) = node.boundingBox
        let centre = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let span = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z, 0.05)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.005
        camera.position = SCNVector3(centre.x + span * 0.9, centre.y + span * 0.6, centre.z - span * 1.6)
        camera.look(at: centre)
        scene.rootNode.addChildNode(camera)
        if cat.mount == .wall {
            // A piece of wall behind it
            let wall = SCNNode(geometry: SCNBox(width: CGFloat(span * 2.2), height: CGFloat(span * 2.2), length: 0.01, chamferRadius: 0))
            wall.geometry?.firstMaterial?.diffuse.contents = UIColor(white: 0.88, alpha: 1)
            wall.position = SCNVector3(centre.x, centre.y, 0.005)
            scene.rootNode.addChildNode(wall)
        }
        return scene
    }
}

extension DrawingColor {
    /// A SwiftUI colour as RGB
    init?(color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        self.init(Double(r), Double(g), Double(b))
    }
}
