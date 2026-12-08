import SwiftUI

struct ElectricalPointForm: View {
    let plan:FloorPlanData
    let canChangeLayer:Bool
    let onSave:(ElectricalPoint)->Void
    let onDelete:(()->Void)?
    let onMove:((ElectricalPoint)->Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var point:ElectricalPoint
    @State private var height:String
    @State private var offset:String
    @State private var showDelete=false
    init(plan:FloorPlanData,point:ElectricalPoint,canChangeLayer:Bool,onSave:@escaping(ElectricalPoint)->Void,onDelete:(()->Void)?,onMove:((ElectricalPoint)->Void)? = nil) {
        self.plan=plan;self.canChangeLayer=canChangeLayer;self.onSave=onSave;self.onDelete=onDelete;self.onMove=onMove
        _point=State(initialValue:point);_height=State(initialValue:Fmt.mm(point.position.z))
        let w=point.wallId.flatMap { plan.wall($0) }
        _offset=State(initialValue:w.map{Fmt.mm(max(0,(point.position.xy-$0.start).dot($0.direction)))} ?? "0")
    }
    private var wall:FloorPlanData.Wall? { point.wallId.flatMap {plan.wall($0)} }
    private var ceiling:Double { max(0,wall?.height ?? point.roomId.flatMap{plan.room($0)?.height} ?? plan.maxHeight) }
    private var proposed:ElectricalPoint? {
        guard let mm=ElectricalDesign.millimeters(height), mm <= (ceiling*1000).rounded() else {return nil}
        var p=point;p.position.z=min(mm/1000,ceiling)
        if let w=wall {
            guard let x=ElectricalDesign.millimeters(offset), x <= ((w.end-w.start).length*1000).rounded() else{return nil}
            let pos=w.start+w.direction*min(x/1000,(w.end-w.start).length);p.position.x=pos.x;p.position.y=pos.y
        }
        return p
    }
    private var inOpening:Bool {
        guard let p=proposed,let w=wall else{return false}
        let x=(p.position.xy-w.start).dot(w.direction)
        return plan.openings(on:w.id).contains { abs(x-$0.centerOffset) < $0.width/2 && p.position.z >= $0.sillHeight && p.position.z <= $0.sillHeight+$0.height }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(EL("Electrical element")) {
                    LabeledContent(EL("Element code"),value:point.code)
                    LabeledContent(EL("Element type"),value:point.kind.title)
                    Picker(EL("Electrical layer"),selection:$point.layer) { ForEach(ElectricalLayer.allCases) {Text($0.title).tag($0)} }.disabled(!canChangeLayer)
                    if let room=point.roomId.flatMap({plan.room($0)}) {LabeledContent(EL("Electrical room"),value:room.name)}
                }
                Section(EL("Electrical position")) {
                    LabeledContent(EL("Height above floor (mm)")) {TextField("0",text:$height).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                    if let w=wall {
                        LabeledContent(EL("Wall ID"),value:w.id)
                        LabeledContent(EL("Distance from wall start (mm)")) {TextField("0",text:$offset).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                        LabeledContent(EL("Scanned wall length (mm)"),value:Fmt.mm((w.end-w.start).length))
                    } else if point.wallId != nil {
                        Button(EL("Detach missing wall reference")) {point.wallId=nil}
                    }
                    if proposed == nil {Text(EL("Enter values within the scanned dimensions")).foregroundStyle(.red).font(.caption)}
                    if inOpening {Label(EL("Point overlaps a door or window"),systemImage:"exclamationmark.triangle").foregroundStyle(.red)}
                    if let onMove { Button(EL("Move element")) { onMove(proposed ?? point) } }
                    if !canChangeLayer { Text(EL("Moving a connected element changes route lengths; review route geometry")).font(.caption).foregroundStyle(.orange) }
                    Text(EL("Suggested heights are editable; verify finished floor on site")).font(.caption).foregroundStyle(.secondary)
                }
                Section(EL("Electrical notes")) {TextField(EL("Electrical notes"),text:$point.notes,axis:.vertical).lineLimit(2...5)}
                if onDelete != nil {Section {Button(EL("Delete element"),role:.destructive){showDelete=true}}}
            }
            .navigationTitle(point.code).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button(EL("Electrical cancel")){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button(EL("Electrical save")){if let p=proposed{onSave(p)}}.disabled(proposed==nil || inOpening)}
            }
            .confirmationDialog(EL("Delete element and connected routes?"),isPresented:$showDelete,titleVisibility:.visible){Button(EL("Delete element"),role:.destructive){onDelete?()}}
        }
    }
}

struct ElectricalRouteForm:View {
    let design:ElectricalDesign
    let onSave:(ElectricalRoute)->Void
    let onDelete:(()->Void)?
    let onGeometry:((ElectricalRoute)->Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var route:ElectricalRoute
    @State private var height:String
    @State private var diameter:String
    @State private var count:String
    @State private var showDelete=false
    init(design:ElectricalDesign,route:ElectricalRoute,onSave:@escaping(ElectricalRoute)->Void,onDelete:(()->Void)?,onGeometry:((ElectricalRoute)->Void)? = nil) {
        self.design=design;self.onSave=onSave;self.onDelete=onDelete;self.onGeometry=onGeometry
        _route=State(initialValue:route);_height=State(initialValue:Fmt.mm(route.elevation));_diameter=State(initialValue:String(route.diameterMM));_count=State(initialValue:String(route.quantity))
    }
    private var proposed:ElectricalRoute? {
        guard let h=ElectricalDesign.millimeters(height),h<=20000,let d=ElectricalDesign.millimeters(diameter),d>=1,d<=1000,let n=ElectricalDesign.millimeters(count),n>=1,n<=1000 else{return nil}
        var r=route;r.elevation=h/1000;r.diameterMM=Int(d);r.quantity=Int(n)
        guard r.length(in:design)>0.001 else{return nil};return r
    }
    var body:some View {
        NavigationStack {
            Form {
                Section(EL("Electrical route")) {
                    LabeledContent(EL("Electrical layer"),value:route.layer.title)
                    LabeledContent(EL("Start element"),value:design.point(route.startId)?.code ?? "—")
                    LabeledContent(EL("End element"),value:design.point(route.endId)?.code ?? "—")
                    LabeledContent(EL("Intermediate vertices"),value:String(route.waypoints.count))
                    if let onGeometry { Button(EL("Edit route geometry")) { if let r=proposed {onGeometry(r)} }.disabled(proposed==nil) }
                }
                Section(EL("Conduit properties")) {
                    LabeledContent(EL("Route elevation (mm)")){TextField("0",text:$height).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                    LabeledContent(EL("Conduit diameter (mm)")){TextField("20",text:$diameter).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                    LabeledContent(EL("Parallel conduits")){TextField("1",text:$count).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                    if let r=proposed {
                        LabeledContent(EL("Run length (m)"),value:String(format:"%.2f",r.length(in:design)))
                        LabeledContent(EL("Total conduit (m)"),value:String(format:"%.2f",r.length(in:design)*Double(r.quantity)))
                        LabeledContent(EL("Changes of direction"),value:String(r.bendCount(in:design)))
                        if design.warning(r){Label(EL("Run exceeds your review limits; consider a pull box"),systemImage:"exclamationmark.triangle").foregroundStyle(.orange)}
                    } else {Text(EL("Check conduit values")).foregroundStyle(.red)}
                    Text(EL("Length includes vertical rises and drops; check route clearance on site")).font(.caption).foregroundStyle(.secondary)
                }
                Section(EL("Electrical notes")){TextField(EL("Electrical notes"),text:$route.notes,axis:.vertical)}
                if onDelete != nil {Section{Button(EL("Delete route"),role:.destructive){showDelete=true}}}
            }.navigationTitle(route.code).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){Button(EL("Electrical cancel")){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button(EL("Electrical save")){if let r=proposed{onSave(r)}}.disabled(proposed==nil)}
                }
                .confirmationDialog(EL("Delete this route?"),isPresented:$showDelete,titleVisibility:.visible){Button(EL("Delete route"),role:.destructive){onDelete?()}}
        }
    }
}

struct ElectricalWallView:View {
    let plan:FloorPlanData
    let wall:FloorPlanData.Wall
    let design:ElectricalDesign
    let kind:ElectricalKind
    let gridStep: Double
    let onPick:(Double,Double)->Void
    @Environment(\.dismiss) private var dismiss
    private var length:Double {max(0.001,(wall.end-wall.start).length)}
    private var height:Double {max(0.001,wall.height)}
    var body:some View {
        NavigationStack {
            VStack(spacing:14) {
                Text(kind.title).font(.headline)
                Text(EL("Tap the elevation to set distance and height")).font(.caption).foregroundStyle(.secondary)
                GeometryReader { geo in
                    let wallWidth = CGFloat(length)
                    let wallHeight = CGFloat(height)
                    let scale: CGFloat = max(1, min((geo.size.width - 48) / wallWidth, (geo.size.height - 64) / wallHeight))
                    let rect = CGRect(x: (geo.size.width - wallWidth * scale) / 2, y: (geo.size.height - wallHeight * scale) / 2, width: wallWidth * scale, height: wallHeight * scale)
                    Canvas { context,_ in
                        context.fill(Path(rect),with:.color(Color(white:0.95)))
                        context.stroke(Path(rect),with:.color(.gray),lineWidth:2)
                        for o in plan.openings(on:wall.id) {
                            let r=CGRect(x:rect.minX+CGFloat(o.centerOffset-o.width/2)*scale,y:rect.maxY-CGFloat(o.sillHeight+o.height)*scale,width:CGFloat(o.width)*scale,height:CGFloat(o.height)*scale)
                            context.fill(Path(r),with:.color(.gray.opacity(0.3)));context.stroke(Path(r),with:.color(.gray),lineWidth:1)
                        }
                        for p in design.points where p.wallId==wall.id {
                            let x=(p.position.xy-wall.start).dot(wall.direction)
                            let center=CGPoint(x:rect.minX+CGFloat(x)*scale,y:rect.maxY-CGFloat(p.position.z)*scale)
                            let r=CGRect(x:center.x-11,y:center.y-11,width:22,height:22)
                            context.fill(Path(ellipseIn:r),with:.color(.white));context.stroke(Path(ellipseIn:r),with:.color(Color(uiColor:p.layer.ink)),lineWidth:2)
                            context.draw(Text(p.kind.symbol).font(.system(size:9,weight:.bold)).foregroundColor(Color(uiColor:p.layer.ink)),at:center)
                        }
                        context.draw(Text(Fmt.mm(length)+" mm").font(.caption).foregroundColor(Color.gray),at:CGPoint(x:rect.midX,y:rect.maxY+14))
                        context.draw(Text(Fmt.mm(height)+" mm").font(.caption).foregroundColor(Color.gray),at:CGPoint(x:rect.midX,y:rect.minY-14))
                    }.contentShape(Rectangle()).onTapGesture { p in
                        guard rect.contains(p) else{return}
                        let raw = Vec2(Double((p.x-rect.minX)/scale),Double((rect.maxY-p.y)/scale))
                        let snapped=ElectricalGeometry.grid(raw,step:gridStep)
                        onPick(min(max(snapped.x,0),length),min(max(snapped.y,0),height))
                    }.environment(\.layoutDirection,.leftToRight)
                }.background(Color.white)
                Text(EL("Horizontal origin is the stored wall start, not necessarily the physical left corner")).font(.caption).foregroundStyle(.secondary).padding()
            }.padding().navigationTitle(EL("Wall elevation")+" · "+wall.id).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button(EL("Electrical cancel")){dismiss()}}}
        }
    }
}

struct ElectricalQuantityView:View {
    let design:ElectricalDesign
    let plan:FloorPlanData
    let onPoint:(ElectricalPoint)->Void
    let onRoute:(ElectricalRoute)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            List {
                Section(EL("Conduit quantities")) {
                    LabeledContent(EL("Total conduit (m)"),value:String(format:"%.2f",design.totalPipeMeters))
                    ForEach(Set(design.routes.map(\.diameterMM)).sorted(),id:\.self){d in LabeledContent("\(d) mm",value:String(format:"%.2f m",design.pipeMeters(diameter:d)))}
                }
                Section(EL("Element quantities")) {
                    ForEach(ElectricalKind.allCases){k in
                        let count=design.points.filter{$0.kind==k}.count
                        if count>0{LabeledContent(k.title,value:String(count))}
                    }
                }
                Section(EL("Electrical elements")) {
                    ForEach(design.points){p in Button{onPoint(p)}label:{HStack{Text(p.code).monospacedDigit();VStack(alignment:.leading){Text(p.kind.title);Text(p.roomId.flatMap{plan.room($0)?.name} ?? "—").font(.caption).foregroundStyle(.secondary)};Spacer();Text(Fmt.mm(p.position.z)+" mm").font(.caption)}}}
                }
                Section(EL("Electrical routes")) {
                    ForEach(design.routes){r in Button{onRoute(r)}label:{HStack{Text(r.code);Text(r.layer.title);Spacer();if design.warning(r){Image(systemName:"exclamationmark.triangle").foregroundStyle(.orange)};Text(String(format:"%.2f m",r.length(in:design))).monospacedDigit()}}}
                }
            }.navigationTitle(EL("Quantities & elements")).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button(EL("Electrical close")){dismiss()}}}
        }
    }
}

struct ElectricalSettingsView:View {
    let onSave:(Double,Int)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var length:String
    @State private var bends:String
    init(design:ElectricalDesign,onSave:@escaping(Double,Int)->Void){self.onSave=onSave;_length=State(initialValue:String(Int(design.maxRunMeters)));_bends=State(initialValue:String(design.maxBends))}
    private var valid:Bool { guard let l=ElectricalDesign.millimeters(length),let b=ElectricalDesign.millimeters(bends) else{return false};return l>=1 && l<=1000 && b<=100 }
    var body:some View {
        NavigationStack {
            Form {
                LabeledContent(EL("Review distance (m)")){TextField("20",text:$length).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                LabeledContent(EL("Review direction changes")){TextField("2",text:$bends).keyboardType(.numberPad).multilineTextAlignment(.trailing)}
                Text(EL("These are project review preferences, not electrical code requirements")).font(.caption).foregroundStyle(.secondary)
            }.navigationTitle(EL("Route settings")).navigationBarTitleDisplayMode(.inline)
                .toolbar{ToolbarItem(placement:.cancellationAction){Button(EL("Electrical cancel")){dismiss()}};ToolbarItem(placement:.confirmationAction){Button(EL("Electrical save")){if let l=ElectricalDesign.millimeters(length),let b=ElectricalDesign.millimeters(bends),valid{onSave(l,Int(b))}}.disabled(!valid)}}
        }
    }
}
