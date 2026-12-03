import SwiftUI

struct ElectricalEditor: View {
    let plan: FloorPlanData
    let onSave: (ElectricalDesign) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var design: ElectricalDesign
    private let initial: ElectricalDesign
    @State private var history: [ElectricalDesign] = []
    @State private var redo: [ElectricalDesign] = []
    @State private var layers = Set(ElectricalLayer.allCases)
    @State private var mode: Mode = .select
    @State private var kind: ElectricalKind = .socket
    @State private var routeLayer: ElectricalLayer = .power
    @State private var start: UUID?
    @State private var waypoints: [Vec2] = []
    @State private var pointDraft: ElectricalPoint?
    @State private var routeDraft: ElectricalRoute?
    @State private var wallDraft: FloorPlanData.Wall?
    @State private var showList = false
    @State private var showSettings = false
    @State private var confirmExit = false
    @State private var message: String?
    @State private var shareFiles: [URL] = []
    @State private var showShare = false

    enum Mode: String, CaseIterable { case select, point, route, wall
        var title: String { EL("Electrical.mode.\(rawValue)") }
    }
    init(plan: FloorPlanData, design: ElectricalDesign, onSave: @escaping (ElectricalDesign) throws -> Void) {
        self.plan = plan; self.initial = design; self.onSave = onSave
        _design = State(initialValue: design)
    }
    private var draftPath: [Vec2] { start.flatMap { design.point($0) }.map { [$0.position.xy] + waypoints } ?? [] }
    private var defaultElevation: Double { max(0, plan.maxHeight - 0.15) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker(EL("Electrical tool"),selection:$mode) {
                    ForEach(Mode.allCases,id:\.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal)
                toolOptions.padding(.horizontal)
                if design.points.contains(where: { p in
                    guard let id = p.wallId else { return false }
                    guard let w = plan.wall(id) else { return true }
                    return Geo.distance(p.position.xy,segment:w.start,w.end) > 0.05 || p.position.z > w.height
                }) {
                    Label(EL("Some wall references need review"),systemImage:"exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).padding(.horizontal)
                }
                ElectricalCanvas(plan:plan,design:design,layers:layers,draft:draftPath,draftLayer:routeLayer,onTap:handleTap)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                Text(hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                HStack {
                    Label("\(design.points.count)",systemImage:"mappin.circle")
                    Spacer()
                    Label("\(design.routes.count)",systemImage:"point.topleft.down.to.point.bottomright.curvepath")
                    Spacer()
                    Text(String(format:"%.2f",design.totalPipeMeters) + " m").monospacedDigit()
                }.font(.subheadline).padding(.horizontal)
                HStack {
                    Button { showList = true } label: { Label(EL("Quantities & elements"),systemImage:"list.bullet.rectangle") }
                    Spacer()
                    Button { exportFiles() } label: { Image(systemName:"square.and.arrow.up").accessibilityLabel(EL("Export electrical files")) }.disabled(design.isEmpty)
                    Button { showSettings = true } label: { Image(systemName:"gearshape").accessibilityLabel(EL("Route settings")) }
                    Menu {
                        ForEach(ElectricalLayer.allCases) { layer in
                            Toggle(isOn:Binding(get:{layers.contains(layer)},set:{ visible in
                                if visible { layers.insert(layer) } else { layers.remove(layer) }
                            })) { Label(layer.title,systemImage:"circle.fill").foregroundStyle(Color(uiColor:layer.ink)) }
                        }
                    } label: { Image(systemName:"square.3.layers.3d").accessibilityLabel(EL("Electrical layers")) }
                }.buttonStyle(.bordered).padding([.horizontal,.bottom])
            }
            .navigationTitle(EL("Electrical design"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(EL("Electrical cancel")) { if design != initial { confirmExit = true } else { dismiss() } }
                }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    Button { undoChange() } label: { Image(systemName:"arrow.uturn.backward") }.disabled(history.isEmpty).accessibilityLabel(EL("Undo change"))
                    Button { redoChange() } label: { Image(systemName:"arrow.uturn.forward") }.disabled(redo.isEmpty).accessibilityLabel(EL("Redo change"))
                    Button(EL("Electrical save")) { guard start == nil else { message = EL("Complete or clear the route draft before saving"); return }; do { try onSave(design); dismiss() } catch { message = EL("Could not save electrical design") + "\n" + error.localizedDescription } }.fontWeight(.semibold)
                }
            }
            .onChange(of:mode) { _,_ in clearRoute() }
            .onChange(of:routeLayer) { _,_ in clearRoute(); layers.insert(routeLayer) }
            .onChange(of:kind) { _,_ in layers.insert(kind.defaultLayer) }
            .sheet(item:$pointDraft) { point in
                ElectricalPointForm(plan:plan,point:point,canChangeLayer: !design.routes.contains { $0.startId == point.id || $0.endId == point.id }, onSave:{ value in
                    change { $0.put(value) }; layers.insert(value.layer); pointDraft = nil
                },onDelete:design.point(point.id) == nil ? nil : { change { $0.removePoint(point.id) }; clearRoute(); pointDraft = nil })
            }
            .sheet(item:$routeDraft,onDismiss:{clearRoute()}) { route in
                ElectricalRouteForm(design:design,route:route,onSave:{ value in
                    change { $0.put(value) }; layers.insert(value.layer); routeDraft = nil; clearRoute()
                },onDelete: design.routes.contains { $0.id == route.id } ? { change { $0.routes.removeAll { $0.id == route.id } }; routeDraft = nil } : nil)
            }
            .sheet(item:$wallDraft,onDismiss:{ if let p = pendingPoint { pendingPoint = nil; pointDraft = p } }) { wall in
                ElectricalWallView(plan:plan,wall:wall,design:design,kind:kind,onPick:{ x,z in
                    let p = makePoint(wall.start + wall.direction*x, wall:wall,height:z)
                    // Present after the first sheet is dismissed, through its onDismiss callback below.
                    pendingPoint = p
                    wallDraft = nil
                })
            }
            .sheet(isPresented:$showList,onDismiss:{ if let p = pendingPoint { pendingPoint = nil; pointDraft = p }; if let r = pendingRoute { pendingRoute = nil; routeDraft = r } }) {
                ElectricalQuantityView(design:design,plan:plan,onPoint:{pendingPoint=$0;showList=false},onRoute:{pendingRoute=$0;showList=false})
            }
            .sheet(isPresented:$showShare) { ShareSheet(items:shareFiles.map { $0 as Any }) }
            .sheet(isPresented:$showSettings) {
                ElectricalSettingsView(design:design,onSave:{ length,bends in change { $0.maxRunMeters=length; $0.maxBends=bends };showSettings=false })
            }
            .confirmationDialog(EL("Discard unsaved electrical changes?"),isPresented:$confirmExit,titleVisibility:.visible) {
                Button(EL("Discard changes"),role:.destructive) { dismiss() }
                Button(EL("Electrical cancel"),role:.cancel) {}
            }
            .alert(EL("Electrical notice"),isPresented:Binding(get:{message != nil},set:{if !$0 {message=nil}})) { Button(EL("Electrical OK")) {message=nil} } message: { Text(message ?? "") }
        }.interactiveDismissDisabled()
    }
    @State private var pendingPoint: ElectricalPoint?
    @State private var pendingRoute: ElectricalRoute?

    @ViewBuilder private var toolOptions: some View {
        switch mode {
        case .point,.wall:
            Picker(EL("Element type"),selection:$kind) { ForEach(ElectricalKind.allCases) { Text($0.title).tag($0) } }.pickerStyle(.menu)
        case .route:
            HStack {
                Picker(EL("Electrical layer"),selection:$routeLayer) { ForEach(ElectricalLayer.allCases) { Text($0.title).tag($0) } }.pickerStyle(.menu)
                Spacer()
                if start != nil {
                    Button { if !waypoints.isEmpty { waypoints.removeLast() } else { clearRoute() } } label: { Image(systemName:"delete.left") }.accessibilityLabel(EL("Remove last vertex"))
                    Button(EL("Clear draft")) { clearRoute() }.font(.caption)
                }
            }
        case .select: Text(EL("Select a point or route")).font(.caption).foregroundStyle(.secondary)
        }
    }
    private var hint: String {
        switch mode {
        case .select: return EL("Tap a symbol or line to edit; pinch to zoom")
        case .point: return EL("Tap the plan to place an element")
        case .wall: return EL("Tap a wall to open its elevation")
        case .route: return start == nil ? EL("Tap the starting electrical point") : EL("Tap bends, then tap the destination point")
        }
    }
    private func exportFiles() {
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Electrical-" + UUID().uuidString, isDirectory: true)
            shareFiles = try ElectricalExport.write(plan: plan, design: design, to: directory)
            showShare = true
        } catch { message = EL("Could not export electrical files") + "\n" + error.localizedDescription }
    }
    private func change(_ edit:(inout ElectricalDesign)->Void) {
        let before = design; edit(&design)
        if before != design { history.append(before); if history.count > 60 { history.removeFirst() }; redo=[] }
    }
    private func undoChange() { if let p=history.popLast() { redo.append(design);design=p;clearRoute() } }
    private func redoChange() { if let p=redo.popLast() { history.append(design);design=p;clearRoute() } }
    private func clearRoute() { start=nil;waypoints=[] }
    private func makePoint(_ p:Vec2,wall:FloorPlanData.Wall?=nil,height:Double?=nil) -> ElectricalPoint {
        let room = plan.rooms.first { Geo.pointInPolygon(p,$0.floorPolygon) } ?? wall.flatMap { w in plan.rooms.first { w.roomIds.contains($0.id) } }
        let ceiling = max(0,wall?.height ?? room?.height ?? plan.maxHeight)
        return ElectricalPoint(code:design.newPointCode(),kind:kind,layer:kind.defaultLayer,position:Vec3(p.x,p.y,height ?? min(ceiling,kind.suggestedHeight(ceiling:ceiling))),wallId:wall?.id,roomId:room?.id)
    }
    private func handleTap(_ p:Vec2,_ tolerance:Double) {
        let nearest = design.points.filter { layers.contains($0.layer) && ($0.position.xy-p).length <= tolerance }.min { ($0.position.xy-p).length < ($1.position.xy-p).length }
        let wall = plan.walls.min { Geo.distance(p,segment:$0.start,$0.end) < Geo.distance(p,segment:$1.start,$1.end) }
        let nearWall = wall.flatMap { Geo.distance(p,segment:$0.start,$0.end) <= tolerance ? $0 : nil }
        let bounds = plan.bounds
        let inBounds = p.x >= bounds.min.x-0.1 && p.x <= bounds.max.x+0.1 && p.y >= bounds.min.y-0.1 && p.y <= bounds.max.y+0.1
        switch mode {
        case .select:
            if let nearest { pointDraft=nearest;return }
            let near = design.routes.filter { layers.contains($0.layer) }.compactMap { r -> (ElectricalRoute,Double)? in
                let path=r.horizontalPath(in:design)
                guard let d=zip(path,path.dropFirst()).map({ Geo.distance(p,segment:$0.0,$0.1) }).min(),d<=tolerance else{return nil};return(r,d)
            }.min { $0.1 < $1.1 }
            routeDraft=near?.0
        case .point:
            guard inBounds || nearWall != nil else { message=EL("Tap inside the drawing bounds");return }
            if kind.wallMounted, let w=nearWall {
                let offset=min(max((p-w.start).dot(w.direction),0),(w.end-w.start).length)
                pointDraft=makePoint(w.start+w.direction*offset,wall:w)
            } else { pointDraft=makePoint(p) }
        case .wall:
            if let w=nearWall { wallDraft=w } else { message=EL("Tap a wall first") }
        case .route:
            if let nearest {
                if let start,let a=design.point(start) {
                    guard design.canConnect(a,nearest,layer:routeLayer) else { message=EL("Choose a different point in the same system");return }
                    routeDraft=ElectricalRoute(code:design.newRouteCode(),layer:routeLayer,startId:a.id,endId:nearest.id,waypoints:waypoints,elevation:defaultElevation,diameterMM:20)
                } else {
                    guard nearest.layer == routeLayer || (nearest.kind == .panel && !routeLayer.isLowVoltage && !nearest.layer.isLowVoltage) else { message=EL("Choose a point in the selected system");return }
                    start=nearest.id
                }
            } else if start != nil, inBounds { waypoints.append(p) }
            else { message=EL("Tap an electrical point first") }
        }
    }
}

private struct ElectricalCanvas: View {
    let plan: FloorPlanData
    let design: ElectricalDesign
    let layers: Set<ElectricalLayer>
    let draft: [Vec2]
    let draftLayer: ElectricalLayer
    let onTap:(Vec2,Double)->Void
    @Environment(\.displayScale) private var displayScale
    @State private var zoom:CGFloat=1
    @GestureState private var pinch:CGFloat=1
    @State private var image:UIImage?
    private struct Key:Equatable { var plan:FloorPlanData;var design:ElectricalDesign;var layers:Set<ElectricalLayer>;var draft:[Vec2];var layer:ElectricalLayer;var size:CGSize;var zoom:CGFloat }
    var body:some View {
        GeometryReader { geo in
            let scale: CGFloat = min(max(zoom*pinch,1),5)
            let size=CGSize(width:max(geo.size.width,120),height:max(geo.size.height,150))
            ScrollView([.horizontal,.vertical],showsIndicators:false) {
                Group { if let image { Image(uiImage:image).resizable().interpolation(.high) } else { Color.white } }
                    .frame(width:size.width*scale,height:size.height*scale).contentShape(Rectangle())
                    .onTapGesture { loc in
                        let layout=FloorPlanRenderer.screenLayout(plan,size:size)
                        let p=layout.planPoint(CGPoint(x:loc.x/scale,y:loc.y/scale))
                        let tolerance: Double = 18.0 / Double(layout.s * scale)
                        onTap(p, max(0.035, tolerance))
                    }
            }
            .simultaneousGesture(MagnificationGesture().updating($pinch){ value,state,_ in state=value }.onEnded { zoom=min(max(zoom*$0,1),5) })
            .task(id:Key(plan:plan,design:design,layers:layers,draft:draft,layer:draftLayer,size:size,zoom:zoom)) {
                image=ElectricalDrawing.image(plan:plan,design:design,size:size,scale:min(displayScale*zoom,4),layers:layers,draft:draft,draftLayer:draftLayer)
            }
        }.background(Color.white).environment(\.layoutDirection,.leftToRight)
    }
}
