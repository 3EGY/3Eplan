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
    @State private var gridMM = 0
    @State private var snapWalls = true
    @State private var orthogonal = false
    @State private var movingPoint: ElectricalPoint?
    @State private var reshapingRoute: ElectricalRoute?
    @State private var selectedVertex = -1
    @State private var insertAfterVertex = false
    @State private var pendingMove: ElectricalPoint?
    @State private var pendingReshape: ElectricalRoute?

    private var editingGeometry: Bool { movingPoint != nil || reshapingRoute != nil }
    private var gridStep: Double { Double(gridMM) / 1000.0 }
    private var canvasDesign: ElectricalDesign {
        var copy = design
        if let route = reshapingRoute { copy.routes.removeAll { $0.id == route.id } }
        return copy
    }

    enum Mode: String, CaseIterable { case select, point, route, wall
        var title: String { EL("Electrical.mode.\(rawValue)") }
    }
    init(plan: FloorPlanData, design: ElectricalDesign, onSave: @escaping (ElectricalDesign) throws -> Void) {
        self.plan = plan; self.initial = design; self.onSave = onSave
        _design = State(initialValue: design)
    }
    private var draftPath: [Vec2] {
        if let r = reshapingRoute, let a = design.point(r.startId), let b = design.point(r.endId) {
            return ElectricalGeometry.path([a.position.xy] + waypoints + [b.position.xy], orthogonal: orthogonal)
        }
        guard let id = start, let a = design.point(id) else { return [] }
        return ElectricalGeometry.path([a.position.xy] + waypoints, orthogonal: orthogonal)
    }
    private var reshapedPreview: ElectricalRoute? {
        guard var r=reshapingRoute, let a=design.point(r.startId), let b=design.point(r.endId) else {return nil}
        r.waypoints=ElectricalGeometry.waypoints(start:a.position.xy,vertices:waypoints,end:b.position.xy,orthogonal:orthogonal)
        return r
    }
    private var defaultElevation: Double { max(0, plan.maxHeight - 0.15) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker(EL("Electrical tool"),selection:$mode) {
                    ForEach(Mode.allCases,id:\.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).padding(.horizontal).disabled(editingGeometry)
                toolOptions.padding(.horizontal)
                drawingOptions.padding(.horizontal)
                if design.points.contains(where: { p in
                    guard let id = p.wallId else { return false }
                    guard let w = plan.wall(id) else { return true }
                    return Geo.distance(p.position.xy,segment:w.start,w.end) > 0.05 || p.position.z > w.height
                }) {
                    Label(EL("Some wall references need review"),systemImage:"exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).padding(.horizontal)
                }
                ElectricalCanvas(plan:plan,design:canvasDesign,layers:layers,draft:draftPath,draftLayer:reshapingRoute?.layer ?? routeLayer, gridStep:gridStep, handles:reshapingRoute == nil ? [] : waypoints, selectedVertex:selectedVertex,onTap:handleTap)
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
                    Button { showList = true } label: { Label(EL("Quantities & elements"),systemImage:"list.bullet.rectangle") }.disabled(editingGeometry)
                    Spacer()
                    Button { exportFiles() } label: { Image(systemName:"square.and.arrow.up").accessibilityLabel(EL("Export electrical files")) }.disabled(design.isEmpty || editingGeometry)
                    Button { showSettings = true } label: { Image(systemName:"gearshape").accessibilityLabel(EL("Route settings")) }.disabled(editingGeometry)
                    Menu {
                        ForEach(ElectricalLayer.allCases) { layer in
                            Toggle(isOn:Binding(get:{layers.contains(layer)},set:{ visible in
                                if visible { layers.insert(layer) } else { layers.remove(layer) }
                            })) { Label(layer.title,systemImage:"circle.fill").foregroundStyle(Color(uiColor:layer.ink)) }
                        }
                    } label: { Image(systemName:"square.3.layers.3d").accessibilityLabel(EL("Electrical layers")) }.disabled(editingGeometry)
                }.buttonStyle(.bordered).padding([.horizontal,.bottom])
            }
            .navigationTitle(EL("Electrical design"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(EL("Electrical cancel")) { if design != initial || editingGeometry || start != nil { confirmExit = true } else { dismiss() } }
                }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    Button { undoChange() } label: { Image(systemName:"arrow.uturn.backward") }.disabled(history.isEmpty || editingGeometry).accessibilityLabel(EL("Undo change"))
                    Button { redoChange() } label: { Image(systemName:"arrow.uturn.forward") }.disabled(redo.isEmpty || editingGeometry).accessibilityLabel(EL("Redo change"))
                    Button(EL("Electrical save")) { guard start == nil && !editingGeometry else { message = EL("Complete or clear the route draft before saving"); return }; do { try onSave(design); dismiss() } catch { message = EL("Could not save electrical design") + "\n" + error.localizedDescription } }.fontWeight(.semibold)
                }
            }
            .onChange(of:mode) { _,_ in clearRoute() }
            .onChange(of:routeLayer) { _,_ in clearRoute(); layers.insert(routeLayer) }
            .onChange(of:kind) { _,_ in layers.insert(kind.defaultLayer) }
            .sheet(item:$pointDraft,onDismiss:{ if let p = pendingMove { pendingMove=nil; movingPoint=p; layers.insert(p.layer) } }) { point in
                ElectricalPointForm(plan:plan,point:point,canChangeLayer: !design.routes.contains { $0.startId == point.id || $0.endId == point.id }, onSave:{ value in
                    change { $0.put(value) }; layers.insert(value.layer); pointDraft = nil
                },onDelete:design.point(point.id) == nil ? nil : { change { $0.removePoint(point.id) }; clearRoute(); pointDraft = nil }, onMove: design.point(point.id) == nil ? nil : { value in pendingMove=value;pointDraft=nil })
            }
            .sheet(item:$routeDraft,onDismiss:{clearRoute(); if let r = pendingReshape { pendingReshape=nil; beginReshape(r) } }) { route in
                ElectricalRouteForm(design:design,route:route,onSave:{ value in
                    change { $0.put(value) }; layers.insert(value.layer); routeDraft = nil; clearRoute()
                },onDelete: design.routes.contains { $0.id == route.id } ? { change { $0.routes.removeAll { $0.id == route.id } }; routeDraft = nil } : nil, onGeometry: design.routes.contains { $0.id == route.id } ? { value in pendingReshape=value;routeDraft=nil } : nil)
            }
            .sheet(item:$wallDraft,onDismiss:{ if let p = pendingPoint { pendingPoint = nil; pointDraft = p } }) { wall in
                ElectricalWallView(plan:plan,wall:wall,design:design,kind:kind,gridStep:gridStep,onPick:{ x,z in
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
        if let p = movingPoint {
            HStack {
                Text(EL("Move element") + " · " + p.code).font(.subheadline)
                Spacer()
                Button(EL("Electrical cancel")) { movingPoint=nil }
            }
        } else if let r = reshapingRoute {
            VStack(spacing:4) {
                HStack {
                    Text(EL("Edit route geometry") + " · " + r.code).font(.subheadline)
                    Spacer()
                    Button(EL("Electrical cancel")) { clearRoute() }
                    Button(EL("Finish geometry")) { finishReshape() }.fontWeight(.semibold)
                }
                HStack {
                    Picker(EL("Vertex"), selection:$selectedVertex) {
                        Text(EL("Append vertex")).tag(-1)
                        ForEach(waypoints.indices,id:\.self) { i in Text(EL("Vertex") + " \(i+1)").tag(i) }
                    }.pickerStyle(.menu).onChange(of:selectedVertex) { _,_ in insertAfterVertex=false }
                    Spacer()
                    Button { if waypoints.indices.contains(selectedVertex) { waypoints.remove(at:selectedVertex);selectedVertex = -1 } else if !waypoints.isEmpty { waypoints.removeLast() } } label: { Image(systemName:"delete.left") }.disabled(waypoints.isEmpty).accessibilityLabel(EL("Remove vertex"))
                    Button(EL("Reset vertices")) { waypoints=r.waypoints;selectedVertex = -1 }.font(.caption)
                    Button(EL("Clear vertices")) { waypoints=[];selectedVertex = -1 }.font(.caption)
                }
                HStack {
                    if selectedVertex >= 0 {
                        Toggle(EL("Insert after vertex"),isOn:$insertAfterVertex).toggleStyle(.button)
                    }
                    if let r=reshapedPreview {
                        Text(String(format:"%.2f m",r.length(in:design)) + " · " + EL("Changes of direction") + " \(r.bendCount(in:design))")
                            .foregroundStyle(design.warning(r) ? Color.orange : Color.secondary)
                    }
                }.font(.caption)
            }
        } else {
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
    }
    private var drawingOptions: some View {
        HStack(spacing:8) {
            Menu {
                Picker(EL("Grid snap"), selection:$gridMM) {
                    Text(EL("Snap off")).tag(0)
                    ForEach([10,50,100,250,500],id:\.self) { mm in Text("\(mm) mm").tag(mm) }
                }
            } label: { Label(gridMM == 0 ? EL("Snap off") : "\(gridMM) mm",systemImage:"grid") }
            Toggle(isOn:$snapWalls) { Label(EL("Wall snap"),systemImage:"scope") }.toggleStyle(.button)
            Toggle(isOn:$orthogonal) { Label("90°",systemImage:"angle") }.toggleStyle(.button).accessibilityLabel(EL("Orthogonal routing"))
        }.font(.caption).buttonStyle(.bordered)
    }
    private var hint: String {
        if movingPoint != nil { return EL("Tap the new element position") }
        if reshapingRoute != nil { return EL(insertAfterVertex ? "Tap to insert the new vertex" : "Choose a vertex then tap to move it, or append a vertex") }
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
    private func clearRoute() { start=nil;waypoints=[];reshapingRoute=nil;selectedVertex = -1;insertAfterVertex=false }
    private func beginReshape(_ route: ElectricalRoute) {
        clearRoute(); reshapingRoute=route;waypoints=route.waypoints
        orthogonal=false;layers.insert(route.layer)
    }
    private func finishReshape() {
        guard let r=reshapedPreview else {return}
        guard r.length(in:design)>0.001 else {message=EL("Check conduit values");return}
        clearRoute();routeDraft=r
    }
    private func gridPosition(_ p: Vec2) -> Vec2 {
        ElectricalGeometry.clamp(ElectricalGeometry.grid(p,step:gridStep),bounds:plan.bounds)
    }
    private func placedPosition(_ p: Vec2, kind: ElectricalKind, nearWall: FloorPlanData.Wall?) -> (Vec2,FloorPlanData.Wall?) {
        if snapWalls, kind.wallMounted, let wall=nearWall { return (ElectricalGeometry.project(p,onto:wall,step:gridStep),wall) }
        return (gridPosition(p),nil)
    }
    private func move(_ point: ElectricalPoint, to p: Vec2, wall: FloorPlanData.Wall?) -> ElectricalPoint {
        var result=point
        result.position.x=p.x;result.position.y=p.y;result.wallId=wall?.id
        let room=plan.rooms.first { Geo.pointInPolygon(p,$0.floorPolygon) } ?? wall.flatMap { w in plan.rooms.first { w.roomIds.contains($0.id) } }
        result.roomId=room?.id
        // Preserve height. The form requires a valid height before committing.
        return result
    }
    private func makePoint(_ p:Vec2,wall:FloorPlanData.Wall?=nil,height:Double?=nil) -> ElectricalPoint {
        let room = plan.rooms.first { Geo.pointInPolygon(p,$0.floorPolygon) } ?? wall.flatMap { w in plan.rooms.first { w.roomIds.contains($0.id) } }
        let ceiling = max(0,wall?.height ?? room?.height ?? plan.maxHeight)
        return ElectricalPoint(code:design.newPointCode(),kind:kind,layer:kind.defaultLayer,position:Vec3(p.x,p.y,height ?? min(ceiling,kind.suggestedHeight(ceiling:ceiling))),wallId:wall?.id,roomId:room?.id)
    }
    private func handleTap(_ p:Vec2,_ tolerance:Double) {
        let nearest = design.points.filter { layers.contains($0.layer) && ($0.position.xy-p).length <= tolerance }.min { ($0.position.xy-p).length < ($1.position.xy-p).length }
        let nearWall = ElectricalGeometry.nearestWall(p,in:plan.walls,tolerance:tolerance)
        let bounds = plan.bounds
        let inBounds = p.x >= bounds.min.x-0.1 && p.x <= bounds.max.x+0.1 && p.y >= bounds.min.y-0.1 && p.y <= bounds.max.y+0.1
        if let point=movingPoint {
            guard inBounds || nearWall != nil else {message=EL("Tap inside the drawing bounds");return}
            let (position,wall)=placedPosition(p,kind:point.kind,nearWall:nearWall)
            movingPoint=nil;pointDraft=move(point,to:position,wall:wall);return
        }
        if reshapingRoute != nil {
            guard inBounds else {message=EL("Tap inside the drawing bounds");return}
            let v=gridPosition(p)
            if waypoints.indices.contains(selectedVertex) {
                if insertAfterVertex {waypoints.insert(v,at:selectedVertex+1)} else {waypoints[selectedVertex]=v}
                selectedVertex = -1;insertAfterVertex=false
            }
            else {waypoints.append(v)}
            return
        }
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
            let (position,wall)=placedPosition(p,kind:kind,nearWall:nearWall)
            pointDraft=makePoint(position,wall:wall)
        case .wall:
            if let w=nearWall { wallDraft=w } else { message=EL("Tap a wall first") }
        case .route:
            if let nearest {
                if let start,let a=design.point(start) {
                    guard design.canConnect(a,nearest,layer:routeLayer) else { message=EL("Choose a different point in the same system");return }
                    routeDraft=ElectricalRoute(code:design.newRouteCode(),layer:routeLayer,startId:a.id,endId:nearest.id,waypoints:ElectricalGeometry.waypoints(start:a.position.xy,vertices:waypoints,end:nearest.position.xy,orthogonal:orthogonal),elevation:defaultElevation,diameterMM:20)
                } else {
                    guard nearest.layer == routeLayer || (nearest.kind == .panel && !routeLayer.isLowVoltage && !nearest.layer.isLowVoltage) else { message=EL("Choose a point in the selected system");return }
                    start=nearest.id
                }
            } else if start != nil, inBounds { waypoints.append(gridPosition(p)) }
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
    let gridStep: Double
    let handles: [Vec2]
    let selectedVertex: Int
    let onTap:(Vec2,Double)->Void
    @Environment(\.displayScale) private var displayScale
    @State private var zoom:CGFloat=1
    @GestureState private var pinch:CGFloat=1
    @State private var image:UIImage?
    private struct Key:Equatable { var plan:FloorPlanData;var design:ElectricalDesign;var layers:Set<ElectricalLayer>;var draft:[Vec2];var layer:ElectricalLayer;var size:CGSize;var zoom:CGFloat;var handles:[Vec2];var selectedVertex:Int;var gridStep:Double }
    var body:some View {
        GeometryReader { geo in
            let scale: CGFloat = min(max(zoom*pinch,1),5)
            let size=CGSize(width:max(geo.size.width,120),height:max(geo.size.height,150))
            ScrollView([.horizontal,.vertical],showsIndicators:true) {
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
            .task(id:Key(plan:plan,design:design,layers:layers,draft:draft,layer:draftLayer,size:size,zoom:zoom,handles:handles,selectedVertex:selectedVertex,gridStep:gridStep)) {
                image=ElectricalDrawing.image(plan:plan,design:design,size:size,scale:min(displayScale*zoom,4),layers:layers,draft:draft,draftLayer:draftLayer,handles:handles,selectedVertex:selectedVertex,gridStep:gridStep)
            }
            .overlay(alignment:.bottomTrailing) {
                HStack(spacing:6) {
                    Button {zoom=max(1,zoom/1.4)} label: {Image(systemName:"minus.magnifyingglass")}.disabled(zoom<=1).accessibilityLabel(EL("Zoom out"))
                    Button {zoom=1} label: {Text("\(Int(zoom*100))% ").monospacedDigit()}.accessibilityLabel(EL("Reset zoom"))
                    Button {zoom=min(5,zoom*1.4)} label: {Image(systemName:"plus.magnifyingglass")}.disabled(zoom>=5).accessibilityLabel(EL("Zoom in"))
                }.font(.caption).buttonStyle(.bordered).padding(6).background(.regularMaterial,in:RoundedRectangle(cornerRadius:10)).padding(8)
            }
        }.background(Color.white).environment(\.layoutDirection,.leftToRight)
    }
}
