import UIKit

/// Draws the elements and routes of all trades on top of the dimensioned plan.
enum TradeDrawing {
    static func overlay(_ design: TradeDesign, plan: FloorPlanData?, layout: PlanLayout, ctx: CGContext, focus: Trade?, layers: Set<SystemLayer>,
                        selectedId: UUID? = nil, draft: [Vec2] = [], draftLayer: SystemLayer = .power, hidden: Set<String> = []) {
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

        // Runs as on the drawings: side by side where they share a stretch, dashed under the floor, a slash per wire,
        // the code, conduit and wires beside them; kept readable when zoomed out
        let shown = design.routes.filter { layers.contains($0.layer) && !hidden.contains(PlanLayers.routeLayerId($0.layer)) }
        let perMetre = max(layout.s, 1)
        let lanes = RouteDrawing.lanes(shown, in: design, gap: max(RouteDrawing.laneGap, Double(5 * k / perMetre)))
        let enlarge = max(1, Double(7 * k / perMetre) / 0.07)
        for route in shown {
            guard let lane = lanes[route.id] else { continue }
            let emphasized = focus == nil || route.layer.trade == focus
            let color = route.layer.ink.withAlphaComponent(emphasized ? 1 : 0.25)
            var shapes = RouteDrawing.shapes(route, path: lane, in: design, scale: enlarge)
            if !emphasized { shapes.removeAll { if case .text = $0 { return true } else { return false } } }
            PlanSymbols.render(shapes, color: color, width: (route.id == selectedId ? 3.2 : 1.7) * k, ctx: ctx,
                               map: { layout.pt($0) }, pointsPerMetre: layout.s)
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
            if !hidden.isEmpty, hidden.contains(PlanLayers.itemLayerId(item)) { continue }
            let emphasized = focus == nil || item.trade == focus
            PlanSymbols.draw(item, plan: plan, layout: layout, ctx: ctx, scale: k, emphasized: emphasized, selected: item.id == selectedId)
            if emphasized, item.catalog.mount != .floor {
                // The code beyond the symbol, toward the room
                let at = PlanSymbolLibrary.placement(of: item, in: plan)
                let p = layout.pt(item.position.xy)
                let toward = item.catalog.mount == .wall ? at.inward : Vec2(0, -1)
                let reach: CGFloat = PlanSymbolLibrary.isToScale(item.typeId)
                    ? CGFloat(item.resolvedSize.y) * layout.s + 8 * k : 24 * k
                PlanSymbols.label(item.code, at: CGPoint(x: p.x + CGFloat(toward.x) * reach, y: p.y - CGFloat(toward.y) * reach),
                                  font: .systemFont(ofSize: 7 * k, weight: .semibold), color: item.ink, background: true)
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
            overlay(design, plan: plan, layout: layout, ctx: c.cgContext, focus: focus, layers: layers, selectedId: selectedId,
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
                overlay(only, plan: plan, layout: layout, ctx: c.cgContext, focus: trade, layers: Set(SystemLayer.allCases))
                PlanSymbols.label("\(trade.title) – \(tr("preliminary drawing", "رسم مبدئي"))", at: CGPoint(x: page.midX, y: page.maxY - 36),
                                  font: .systemFont(ofSize: 14, weight: .semibold), color: trade.ink, background: false)
            }
            let used = Array(Set(design.items.map(\.typeId))).sorted()
            guard !used.isEmpty else { return }
            c.beginPage()
            UIColor.white.setFill(); UIRectFill(page)
            PlanSymbols.label(tr("Symbol legend", "دليل الرموز"), at: CGPoint(x: page.midX, y: 40), font: .boldSystemFont(ofSize: 22), color: .black, background: false)
            for (i, typeId) in used.prefix(48).enumerated() {
                let x = CGFloat(i / 12) * 290 + 60, y = CGFloat(i % 12) * 60 + 100
                let sample = PlanItem(code: "", typeId: typeId, position: Vec3(0, 0, 0))
                PlanSymbols.drawSample(typeId: typeId, in: CGRect(x: x - 20, y: y - 20, width: 40, height: 40), ctx: c.cgContext,
                                       color: sample.layer == .none ? sample.trade.ink : sample.layer.ink)
                (sample.catalog.title as NSString).draw(at: CGPoint(x: x + 30, y: y - 9),
                                                        withAttributes: [.font: UIFont.systemFont(ofSize: 14), .foregroundColor: UIColor.black])
            }
        }
    }
}
