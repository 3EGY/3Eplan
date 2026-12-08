import UIKit

/// Draws the elements and routes of all trades on top of the dimensioned plan.
enum TradeDrawing {
    static func overlay(_ design: TradeDesign, layout: PlanLayout, ctx: CGContext, focus: Trade?, layers: Set<SystemLayer>,
                        selectedId: UUID? = nil, draft: [Vec2] = [], draftLayer: SystemLayer = .power) {
        let k = max(0.8, layout.k)
        ctx.saveGState()
        defer { ctx.restoreGState() }

        func path(_ vertices: [Vec2], color: UIColor, dashed: Bool, width: CGFloat) {
            guard let first = vertices.first, vertices.count > 1 else { return }
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(width * k)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: dashed ? [6 * k, 4 * k] : [])
            ctx.beginPath()
            ctx.move(to: layout.pt(first))
            for p in vertices.dropFirst() { ctx.addLine(to: layout.pt(p)) }
            ctx.strokePath()
        }

        for route in design.routes where layers.contains(route.layer) {
            let emphasized = focus == nil || route.layer.trade == focus
            let vertices = route.horizontalPath(in: design)
            let color = route.layer.ink.withAlphaComponent(emphasized ? 1 : 0.25)
            path(vertices, color: color, dashed: route.layer.isLowVoltage || route.layer == .drain, width: 2.3)
            if emphasized, vertices.count >= 2 {
                let p = layout.pt((vertices[0] + vertices[1]) * 0.5)
                PlanSymbols.label(route.code, at: CGPoint(x: p.x, y: p.y - 8 * k), font: .systemFont(ofSize: 8 * k, weight: .semibold), color: color, background: true)
            }
        }
        path(draft, color: draftLayer.ink, dashed: true, width: 2.3)
        for v in draft {
            let p = layout.pt(v)
            ctx.setFillColor(draftLayer.ink.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - 3 * k, y: p.y - 3 * k, width: 6 * k, height: 6 * k))
        }
        ctx.setLineDash(phase: 0, lengths: [])

        // Floor elements first so that wall and ceiling symbols stay on top
        let sorted = design.items.sorted { ($0.catalog.mount == .floor ? 0 : 1) < ($1.catalog.mount == .floor ? 0 : 1) }
        for item in sorted where item.layer == .none || layers.contains(item.layer) {
            let emphasized = focus == nil || item.trade == focus
            PlanSymbols.draw(item, layout: layout, ctx: ctx, scale: k, emphasized: emphasized, selected: item.id == selectedId)
            if emphasized, item.catalog.mount != .floor {
                let p = layout.pt(item.position.xy)
                PlanSymbols.label(item.code, at: CGPoint(x: p.x, y: p.y + 15 * k), font: .systemFont(ofSize: 7 * k, weight: .semibold),
                                  color: item.ink, background: true)
            }
        }
    }

    static func image(plan: FloorPlanData, design: TradeDesign, size: CGSize, scale: CGFloat, focus: Trade?,
                      layers: Set<SystemLayer>, selectedId: UUID?, highlightRoomId: String?, draft: [Vec2], draftLayer: SystemLayer,
                      handles: [Vec2] = [], selectedVertex: Int = -1, gridStep: Double = 0) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { c in
            let layout = FloorPlanRenderer.screenLayout(plan, size: size)
            FloorPlanRenderer.draw(plan, in: c.cgContext, layout: layout, highlightRoomId: highlightRoomId)
            drawGrid(layout: layout, ctx: c.cgContext, step: gridStep)
            if focus == .finishes { drawFinishes(plan: plan, design: design, layout: layout, ctx: c.cgContext) }
            overlay(design, layout: layout, ctx: c.cgContext, focus: focus, layers: layers, selectedId: selectedId,
                    draft: draft, draftLayer: draftLayer)
            for (i, v) in handles.enumerated() {
                let p = layout.pt(v)
                let radius: CGFloat = i == selectedVertex ? 10 : 8
                let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                c.cgContext.setFillColor((i == selectedVertex ? UIColor.systemBlue : UIColor.white).cgColor)
                c.cgContext.fillEllipse(in: rect)
                c.cgContext.setStrokeColor(UIColor.systemBlue.cgColor)
                c.cgContext.setLineWidth(1.5)
                c.cgContext.strokeEllipse(in: rect)
                PlanSymbols.label(String(i + 1), at: p, font: .boldSystemFont(ofSize: 10), color: i == selectedVertex ? .white : .systemBlue, background: false)
            }
        }
    }

    /// Finish labels in the middle of each room
    static func drawFinishes(plan: FloorPlanData, design: TradeDesign, layout: PlanLayout, ctx: CGContext) {
        let k = max(0.8, layout.k)
        for room in plan.rooms where room.floorPolygon.count >= 3 {
            let c = layout.pt(Geo.centroid(room.floorPolygon))
            let f = design.finish(for: room.id)
            let lines = SurfaceKind.allCases.map { s -> String in
                let name = f?.finishId(s).flatMap { Catalog.finish($0)?.title } ?? "—"
                return "\(s.title): \(name)"
            }
            let color = f == nil ? UIColor.secondaryLabel : Trade.finishes.ink
            for (i, line) in lines.enumerated() {
                PlanSymbols.label(line, at: CGPoint(x: c.x, y: c.y + CGFloat(i + 1) * 13 * k), font: .systemFont(ofSize: 8.5 * k, weight: .medium),
                                  color: color, background: true)
            }
        }
    }

    /// Hide dense grids rather than drawing thousands of sub-pixel lines; snapping still uses the exact step.
    private static func drawGrid(layout: PlanLayout, ctx: CGContext, step: Double) {
        guard step.isFinite, step > 0, Double(layout.s) * step >= 6 else { return }
        let lo = layout.bmin, hi = layout.bmax
        let nx = (hi.x - lo.x) / step, ny = (hi.y - lo.y) / step
        guard nx.isFinite, ny.isFinite, nx >= 0, ny >= 0, nx <= 250, ny <= 250 else { return }
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setStrokeColor(UIColor.systemGray.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(0.5)
        ctx.beginPath()
        var x = (lo.x / step).rounded(.up) * step
        for _ in 0...Int(nx) + 1 {
            guard x <= hi.x + 1e-8 else { break }
            ctx.move(to: layout.pt(Vec2(x, lo.y))); ctx.addLine(to: layout.pt(Vec2(x, hi.y))); x += step
        }
        var y = (lo.y / step).rounded(.up) * step
        for _ in 0...Int(ny) + 1 {
            guard y <= hi.y + 1e-8 else { break }
            ctx.move(to: layout.pt(Vec2(lo.x, y))); ctx.addLine(to: layout.pt(Vec2(hi.x, y))); y += step
        }
        ctx.strokePath()
    }

    /// A3 PDF: one page per trade that has content, then a legend of the symbols used.
    static func pdf(plan: FloorPlanData, design: TradeDesign) -> Data {
        let page = CGRect(x: 0, y: 0, width: 1191, height: 842)
        let trades = Trade.allCases.filter { t in t == .finishes ? !design.finishes.isEmpty : !design.items(for: t).isEmpty }
        return UIGraphicsPDFRenderer(bounds: page).pdfData { c in
            for trade in trades {
                c.beginPage()
                let layout = PlanLayout(plan: plan, rect: CGRect(x: 0, y: 0, width: page.width, height: page.height - 60))
                FloorPlanRenderer.draw(plan, in: c.cgContext, layout: layout, highlightRoomId: nil)
                if trade == .finishes { drawFinishes(plan: plan, design: design, layout: layout, ctx: c.cgContext) }
                var only = design
                only.items = design.items(for: trade)
                only.routes = design.routes.filter { $0.layer.trade == trade }
                overlay(only, layout: layout, ctx: c.cgContext, focus: trade, layers: Set(SystemLayer.allCases))
                PlanSymbols.label("\(trade.title) – \(tr("preliminary drawing", "رسم مبدئي"))", at: CGPoint(x: page.midX, y: page.maxY - 36),
                                  font: .systemFont(ofSize: 14, weight: .semibold), color: trade.ink, background: false)
            }
            let used = Array(Set(design.items.map(\.typeId))).sorted()
            guard !used.isEmpty else { return }
            c.beginPage()
            UIColor.white.setFill(); UIRectFill(page)
            PlanSymbols.label(tr("Symbol legend", "دليل الرموز"), at: CGPoint(x: page.midX, y: 40), font: .boldSystemFont(ofSize: 22), color: .black, background: false)
            let layout = PlanLayout(plan: plan, rect: page)
            for (i, typeId) in used.prefix(48).enumerated() {
                let x = CGFloat(i / 12) * 290 + 60, y = CGFloat(i % 12) * 60 + 100
                let sample = PlanItem(code: "", typeId: typeId, position: Vec3(0, 0, 0))
                let p = CGPoint(x: x, y: y)
                let shifted = PlanItem(code: "", typeId: typeId, position: Vec3(layout.planPoint(p).x, layout.planPoint(p).y, 0))
                if sample.catalog.mount == .floor {
                    c.cgContext.setStrokeColor(sample.trade.ink.cgColor)
                    c.cgContext.stroke(CGRect(x: x - 14, y: y - 10, width: 28, height: 20))
                    PlanSymbols.label(sample.catalog.code, at: p, font: .boldSystemFont(ofSize: 9), color: sample.trade.ink, background: false)
                } else {
                    PlanSymbols.draw(shifted, layout: layout, ctx: c.cgContext, scale: 1.4, emphasized: true)
                }
                (sample.catalog.title as NSString).draw(at: CGPoint(x: x + 26, y: y - 9),
                                                        withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black])
            }
        }
    }
}
