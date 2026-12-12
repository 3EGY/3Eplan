import SwiftUI
import UIKit

/// Colours and plan symbols shared by the 2D plan, the wall elevation, the 3D model and the camera view.
extension DrawingColor {
    var ui: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
}

/// Trade and network colours come from the shared table (with the ones set in Settings), so the plan, the 3D model and
/// the exports agree
extension Trade {
    var ink: UIColor { Model3D.color(self).ui }
    var color: Color { Color(uiColor: ink) }
}

extension SystemLayer {
    var ink: UIColor { (Model3D.color(self) ?? DrawingColor(0.35, 0.35, 0.35)).ui }
}

extension ItemStatus {
    /// Existing elements are drawn grey-green (as found), proposed ones in the trade colour.
    func ink(for item: PlanItem) -> UIColor {
        self == .existing ? UIColor(red: 0.20, green: 0.55, blue: 0.30, alpha: 1) : item.layer == .none ? item.trade.ink : item.layer.ink
    }
    var icon: String { self == .existing ? "checkmark.seal" : "sparkles" }
}

extension PlanItem {
    var ink: UIColor { status.ink(for: self) }
    var color: Color { Color(uiColor: ink) }
}

/// Small rounded label used across the trade screens.
struct TradeBadge: View {
    let text: String
    var color: Color = .accentColor
    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
    }
}

/// Horizontal bar of the five trades.
struct TradeBar: View {
    @Binding var selection: Trade
    var counts: [Trade: Int] = [:]
    var compact = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Trade.allCases) { trade in
                    Button { selection = trade } label: {
                        HStack(spacing: 6) {
                            Image(systemName: trade.icon)
                            Text(trade.title).lineLimit(1)
                            if let n = counts[trade], n > 0 {
                                Text("\(n)").font(.caption2.monospacedDigit()).padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(.white.opacity(selection == trade ? 0.25 : 0), in: Capsule())
                            }
                        }
                        .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, compact ? 6 : 8)
                        .foregroundStyle(selection == trade ? Color.white : trade.color)
                        .background(selection == trade ? trade.color : trade.color.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == trade ? .isSelected : [])
                }
            }
            .padding(.horizontal)
        }
    }
}

/// Existing / proposed switch.
struct StatusPicker: View {
    @Binding var status: ItemStatus
    var body: some View {
        Picker(tr("Status", "الحالة"), selection: $status) {
            ForEach(ItemStatus.allCases) { s in Label(s.title, systemImage: s.icon).tag(s) }
        }
        .pickerStyle(.segmented)
    }
}

/// A short message that fades after a few seconds (rule results, errors).
struct ToastView: View {
    let text: String
    var isError = false
    var body: some View {
        Label(text, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(isError ? Color.red : Color.green)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .multilineTextAlignment(.center)
    }
}

enum PlanSymbols {
    /// Draws one element with its CAD symbol (the same shapes as the PDF and DXF). Signs keep a readable size on small
    /// screens; furniture, fixtures and units are drawn to their real size.
    static func draw(_ item: PlanItem, plan: FloorPlanData?, layout: PlanLayout, ctx: CGContext, scale k: CGFloat,
                     emphasized: Bool, selected: Bool = false) {
        let color = item.ink.withAlphaComponent(emphasized ? 1 : 0.35)
        let toScale = PlanSymbolLibrary.isToScale(item.typeId)
        var shapes: [DrawingShape]
        if toScale {
            shapes = PlanSymbolLibrary.shapes(for: item, in: plan)
        } else {
            let look = TradeLook.current.scale(for: item.trade)
            let onScreen = TradeLook.symbolRadius * look * Double(layout.s)
            let grow = max(1, Double(8 * k) / max(onScreen, 0.01))
            shapes = PlanSymbolLibrary.shapes(typeId: item.typeId, size: item.resolvedSize,
                                              at: PlanSymbolLibrary.placement(of: item, in: plan), scale: look * grow)
        }
        if selected, let box = bounds(shapes, layout: layout) {
            ctx.saveGState()
            ctx.setFillColor(UIColor.systemBlue.withAlphaComponent(0.12).cgColor)
            ctx.setStrokeColor(UIColor.systemBlue.cgColor)
            ctx.setLineWidth(1.5 * k)
            ctx.setLineDash(phase: 0, lengths: [4 * k, 3 * k])
            let path = UIBezierPath(roundedRect: box.insetBy(dx: -5 * k, dy: -5 * k), cornerRadius: 5 * k)
            ctx.addPath(path.cgPath); ctx.fillPath()
            ctx.addPath(path.cgPath); ctx.strokePath()
            ctx.restoreGState()
        }
        render(shapes, color: color, width: (toScale ? 0.9 : 1.15) * k * (selected ? 1.6 : 1), fill: emphasized ? 1 : 0.35,
               ctx: ctx, map: layout.pt, pointsPerMetre: layout.s)
        if item.status == .existing, !toScale, let box = bounds(shapes, layout: layout) {
            // Existing elements: a small E in the corner
            label("E", at: CGPoint(x: box.maxX + 3 * k, y: box.minY), font: .systemFont(ofSize: 6 * k, weight: .heavy), color: color, background: false)
        }
    }

    /// Plan shapes on a canvas: `map` turns plan metres into canvas points
    static func render(_ shapes: [DrawingShape], color: UIColor, width: CGFloat, fill: CGFloat = 1, ctx: CGContext,
                       map: (Vec2) -> CGPoint, pointsPerMetre: CGFloat) {
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.withAlphaComponent(min(1, 0.9 * fill)).cgColor)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        for shape in shapes {
            switch shape {
            case .line(let a, let b):
                ctx.move(to: map(a)); ctx.addLine(to: map(b)); ctx.strokePath()
            case .polyline(let points, let closed, let filled):
                guard let first = points.first else { continue }
                ctx.move(to: map(first))
                for q in points.dropFirst() { ctx.addLine(to: map(q)) }
                if closed { ctx.closePath() }
                ctx.drawPath(using: filled ? .fillStroke : .stroke)
            case .circle(let c, let radius, let filled):
                let p = map(c), r = CGFloat(radius) * pointsPerMetre
                let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
                if filled { ctx.fillEllipse(in: rect) }
                ctx.strokeEllipse(in: rect)
            case .arc(let c, let radius, let start, let end):
                var sweep = end - start
                while sweep <= 0 { sweep += 360 }
                let n = max(6, Int(sweep / 10))
                for k in 0...n {
                    let a = (start + sweep * Double(k) / Double(n)) * .pi / 180
                    let q = map(c + Vec2(cos(a), sin(a)) * radius)
                    if k == 0 { ctx.move(to: q) } else { ctx.addLine(to: q) }
                }
                ctx.strokePath()
            case .text(let text, let at, let height, let angle, _):
                let size = max(4, CGFloat(height) * pointsPerMetre)
                let p = map(at)
                let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
                let s = (text as NSString).size(withAttributes: attributes)
                ctx.saveGState()
                ctx.translateBy(x: p.x, y: p.y)
                ctx.rotate(by: -CGFloat(angle * .pi / 180))
                (text as NSString).draw(at: CGPoint(x: -s.width / 2, y: -s.height / 2), withAttributes: attributes)
                ctx.restoreGState()
            }
        }
    }

    /// The canvas box around the shapes
    static func bounds(_ shapes: [DrawingShape], layout: PlanLayout) -> CGRect? {
        var pts: [CGPoint] = []
        for shape in shapes {
            switch shape {
            case .line(let a, let b): pts += [layout.pt(a), layout.pt(b)]
            case .polyline(let points, _, _): pts += points.map(layout.pt)
            case .circle(let c, let r, _), .arc(let c, let r, _, _):
                let p = layout.pt(c), d = CGFloat(r) * layout.s
                pts += [CGPoint(x: p.x - d, y: p.y - d), CGPoint(x: p.x + d, y: p.y + d)]
            case .text(_, let at, _, _, _): pts.append(layout.pt(at))
            }
        }
        guard let first = pts.first else { return nil }
        return pts.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// A symbol on its own in a box (legends and pickers)
    static func drawSample(typeId: String, in box: CGRect, ctx: CGContext, color: UIColor) {
        let shapes = PlanSymbolLibrary.sample(typeId: typeId, at: Vec2(0, 0))
        var lo = Vec2(Double.infinity, Double.infinity), hi = Vec2(-Double.infinity, -Double.infinity)
        func add(_ p: Vec2) { lo = Vec2(min(lo.x, p.x), min(lo.y, p.y)); hi = Vec2(max(hi.x, p.x), max(hi.y, p.y)) }
        for shape in shapes {
            switch shape {
            case .line(let a, let b): add(a); add(b)
            case .polyline(let points, _, _): points.forEach(add)
            case .circle(let c, let r, _), .arc(let c, let r, _, _): add(c - Vec2(r, r)); add(c + Vec2(r, r))
            case .text(_, let at, _, _, _): add(at)
            }
        }
        guard lo.x <= hi.x else { return }
        let span = max(hi.x - lo.x, hi.y - lo.y, 0.05)
        let s = CGFloat(Double(min(box.width, box.height)) / span)
        let mid = (lo + hi) * 0.5
        render(shapes, color: color, width: 1.1, ctx: ctx,
               map: { p in CGPoint(x: box.midX + CGFloat(p.x - mid.x) * s, y: box.midY - CGFloat(p.y - mid.y) * s) },
               pointsPerMetre: s)
    }

    static func label(_ text: String, at p: CGPoint, font: UIFont, color: UIColor, background: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let s = (text as NSString).size(withAttributes: attributes)
        let rect = CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height)
        if background { UIColor.white.withAlphaComponent(0.92).setFill(); UIRectFill(rect.insetBy(dx: -2, dy: -1)) }
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }
}
