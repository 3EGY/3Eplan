import UIKit

extension ElectricalLayer {
    var ink: UIColor {
        switch self {
        case .power: return UIColor(red: 0.78, green: 0.15, blue: 0.14, alpha: 1)
        case .lighting: return UIColor(red: 0.65, green: 0.42, blue: 0.02, alpha: 1)
        case .data: return UIColor(red: 0.10, green: 0.32, blue: 0.78, alpha: 1)
        case .fire: return UIColor(red: 0.76, green: 0.28, blue: 0.04, alpha: 1)
        case .camera: return UIColor(red: 0.49, green: 0.22, blue: 0.70, alpha: 1)
        }
    }
}

enum ElectricalDrawing {
    static func overlay(_ design: ElectricalDesign, layout: PlanLayout, ctx: CGContext,
                        layers: Set<ElectricalLayer>, draft: [Vec2] = [], draftLayer: ElectricalLayer = .power) {
        let k = max(0.8, layout.k)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        func path(_ vertices: [Vec2], layer: ElectricalLayer, dashed: Bool) {
            guard let first = vertices.first, vertices.count > 1 else { return }
            ctx.setStrokeColor(layer.ink.cgColor)
            ctx.setLineWidth(2.3 * k)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: dashed ? [6*k, 4*k] : [])
            ctx.beginPath()
            ctx.move(to: layout.pt(first))
            for p in vertices.dropFirst() { ctx.addLine(to: layout.pt(p)) }
            ctx.strokePath()
        }
        for route in design.routes where layers.contains(route.layer) {
            let vertices = route.horizontalPath(in: design)
            path(vertices, layer: route.layer, dashed: route.layer.isLowVoltage)
            if vertices.count >= 2 {
                let mid = (vertices[0] + vertices[1]) * 0.5
                let p = layout.pt(mid)
                label(route.code, at: CGPoint(x: p.x, y: p.y - 8*k), font: .systemFont(ofSize: 8*k, weight: .semibold), color: route.layer.ink, background: true)
            }
        }
        path(draft, layer: draftLayer, dashed: true)
        for v in draft {
            let p = layout.pt(v)
            ctx.setFillColor(draftLayer.ink.cgColor)
            ctx.fillEllipse(in: CGRect(x:p.x-3*k,y:p.y-3*k,width:6*k,height:6*k))
        }
        ctx.setLineDash(phase: 0, lengths: [])
        for point in design.points where layers.contains(point.layer) {
            symbol(point.kind, color: point.layer.ink, at: layout.pt(point.position.xy), scale: k, ctx: ctx)
            let p = layout.pt(point.position.xy)
            label(point.code, at: CGPoint(x:p.x,y:p.y+15*k), font:.systemFont(ofSize:8*k,weight:.semibold), color:point.layer.ink, background:true)
        }
    }

    static func symbol(_ kind: ElectricalKind, color: UIColor, at p: CGPoint, scale k: CGFloat, ctx: CGContext) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setLineWidth(1.5*k); ctx.setStrokeColor(color.cgColor); ctx.setFillColor(UIColor.white.cgColor)
        let r = CGRect(x:p.x-10*k,y:p.y-10*k,width:20*k,height:20*k)
        switch kind {
        case .panel, .collector, .junction, .network, .ac:
            ctx.fill(r); ctx.stroke(r)
        default:
            ctx.fillEllipse(in:r); ctx.strokeEllipse(in:r)
        }
        label(kind.symbol, at:p, font:.systemFont(ofSize:8*k,weight:.bold), color:color, background:false)
    }

    private static func label(_ text: String, at p: CGPoint, font: UIFont, color: UIColor, background: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [.font:font, .foregroundColor:color]
        let s = (text as NSString).size(withAttributes: attributes)
        let rect = CGRect(x:p.x-s.width/2,y:p.y-s.height/2,width:s.width,height:s.height)
        if background { UIColor.white.withAlphaComponent(0.92).setFill(); UIRectFill(rect.insetBy(dx:-2,dy:-1)) }
        (text as NSString).draw(in:rect,withAttributes:attributes)
    }

    static func image(plan: FloorPlanData, design: ElectricalDesign, size: CGSize, scale: CGFloat,
                      layers: Set<ElectricalLayer>, draft: [Vec2], draftLayer: ElectricalLayer, handles: [Vec2] = [], selectedVertex: Int = -1, gridStep: Double = 0) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = scale; format.opaque = true
        return UIGraphicsImageRenderer(size:size,format:format).image { c in
            let layout = FloorPlanRenderer.screenLayout(plan,size:size)
            FloorPlanRenderer.draw(plan,in:c.cgContext,layout:layout,highlightRoomId:nil)
            drawGrid(layout:layout,ctx:c.cgContext,step:gridStep)
            overlay(design,layout:layout,ctx:c.cgContext,layers:layers,draft:draft,draftLayer:draftLayer)
            for (i,v) in handles.enumerated() {
                let p=layout.pt(v)
                let radius: CGFloat = i == selectedVertex ? 10 : 8
                let rect=CGRect(x:p.x-radius,y:p.y-radius,width:radius*2,height:radius*2)
                c.cgContext.setFillColor((i == selectedVertex ? UIColor.systemBlue : UIColor.white).cgColor)
                c.cgContext.fillEllipse(in:rect)
                c.cgContext.setStrokeColor(UIColor.systemBlue.cgColor)
                c.cgContext.setLineWidth(1.5);c.cgContext.strokeEllipse(in:rect)
                label(String(i+1),at:p,font:.boldSystemFont(ofSize:10),color:i == selectedVertex ? .white : .systemBlue,background:false)
            }
        }
    }

    // Hide dense visual grids rather than drawing thousands of sub-pixel lines.
    // Snapping still uses the exact configured step even when the grid is not visible.
    private static func drawGrid(layout: PlanLayout, ctx: CGContext, step: Double) {
        guard step.isFinite, step > 0, Double(layout.s) * step >= 6 else { return }
        let lo=layout.bmin, hi=layout.bmax
        let nx=(hi.x-lo.x)/step, ny=(hi.y-lo.y)/step
        guard nx.isFinite, ny.isFinite, nx>=0, ny>=0, nx<=250, ny<=250 else{return}
        ctx.saveGState(); defer {ctx.restoreGState()}
        ctx.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(0.5)
        ctx.beginPath()
        var x=(lo.x/step).rounded(.up)*step
        for _ in 0...Int(nx)+1 {
            guard x<=hi.x+1e-8 else{break}
            ctx.move(to:layout.pt(Vec2(x,lo.y)));ctx.addLine(to:layout.pt(Vec2(x,hi.y)));x += step
        }
        var y=(lo.y/step).rounded(.up)*step
        for _ in 0...Int(ny)+1 {
            guard y<=hi.y+1e-8 else{break}
            ctx.move(to:layout.pt(Vec2(lo.x,y)));ctx.addLine(to:layout.pt(Vec2(hi.x,y)));y += step
        }
        ctx.strokePath()
    }

    static func pdf(plan: FloorPlanData, design: ElectricalDesign) -> Data {
        let page = CGRect(x:0,y:0,width:1191,height:842)
        return UIGraphicsPDFRenderer(bounds:page).pdfData { c in
            c.beginPage()
            // Reserve the bottom margin for the separate electrical legend.
            let layout = PlanLayout(plan:plan,rect:CGRect(x:0,y:0,width:page.width,height:page.height-68))
            FloorPlanRenderer.draw(plan,in:c.cgContext,layout:layout,highlightRoomId:nil)
            overlay(design,layout:layout,ctx:c.cgContext,layers:Set(ElectricalLayer.allCases))
            let font = UIFont.systemFont(ofSize:12,weight:.semibold)
            label(EL("Electrical drawing – preliminary"), at:CGPoint(x:page.midX,y:page.maxY-51),font:font,color:.black,background:false)
            for (i, layer) in ElectricalLayer.allCases.enumerated() {
                label(layer.title,at:CGPoint(x:page.width*(CGFloat(i)+0.5)/CGFloat(ElectricalLayer.allCases.count),y:page.maxY-30),font:font,color:layer.ink,background:false)
            }
            c.beginPage()
            UIColor.white.setFill(); UIRectFill(page)
            label(EL("Electrical symbol legend"),at:CGPoint(x:page.midX,y:45),font:.boldSystemFont(ofSize:22),color:.black,background:false)
            for (i,kind) in ElectricalKind.allCases.enumerated() {
                let x = CGFloat(i/7)*560+100, y = CGFloat(i%7)*90+120
                symbol(kind,color:kind.defaultLayer.ink,at:CGPoint(x:x,y:y),scale:1.5,ctx:c.cgContext)
                (kind.title as NSString).draw(at:CGPoint(x:x+35,y:y-10),withAttributes:[.font:UIFont.systemFont(ofSize:18),.foregroundColor:UIColor.black])
            }
        }
    }
}

func EL(_ key: String) -> String { NSLocalizedString(key, comment: "") }

// The same files are used for the stand-alone electrical share and the original ZIP.
enum ElectricalExport {
    static func write(plan: FloorPlanData, design: ElectricalDesign, to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = ["electrical.json", "electrical_points.csv", "electrical_routes.csv", "electrical_quantities.csv", "electrical_plan.pdf"].map { directory.appendingPathComponent($0) }
        try JSONCoding.encoder.encode(design).write(to: files[0], options: .atomic)
        try design.pointCSV().write(to: files[1], atomically: true, encoding: .utf8)
        try design.routeCSV().write(to: files[2], atomically: true, encoding: .utf8)
        try design.quantitiesCSV().write(to: files[3], atomically: true, encoding: .utf8)
        try ElectricalDrawing.pdf(plan: plan, design: design).write(to: files[4], options: .atomic)
        return files
    }
}
