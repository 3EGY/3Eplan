import SwiftUI
import UIKit

/// Colours and plan symbols shared by the 2D plan, the wall elevation, the 3D model and the camera view.
extension Trade {
    var ink: UIColor {
        switch self {
        case .electrical: return UIColor(red: 0.85, green: 0.45, blue: 0.05, alpha: 1)
        case .plumbing: return UIColor(red: 0.10, green: 0.45, blue: 0.85, alpha: 1)
        case .finishes: return UIColor(red: 0.55, green: 0.30, blue: 0.75, alpha: 1)
        case .carpentry: return UIColor(red: 0.55, green: 0.36, blue: 0.20, alpha: 1)
        case .furniture: return UIColor(red: 0.15, green: 0.55, blue: 0.45, alpha: 1)
        }
    }
    var color: Color { Color(uiColor: ink) }
}

extension SystemLayer {
    var ink: UIColor {
        switch self {
        case .power: return UIColor(red: 0.78, green: 0.15, blue: 0.14, alpha: 1)
        case .lighting: return UIColor(red: 0.80, green: 0.50, blue: 0.02, alpha: 1)
        case .data: return UIColor(red: 0.10, green: 0.32, blue: 0.78, alpha: 1)
        case .fire: return UIColor(red: 0.76, green: 0.28, blue: 0.04, alpha: 1)
        case .camera: return UIColor(red: 0.49, green: 0.22, blue: 0.70, alpha: 1)
        case .coldWater: return UIColor(red: 0.05, green: 0.55, blue: 0.85, alpha: 1)
        case .hotWater: return UIColor(red: 0.85, green: 0.25, blue: 0.25, alpha: 1)
        case .drain: return UIColor(red: 0.40, green: 0.40, blue: 0.40, alpha: 1)
        case .none: return UIColor(red: 0.35, green: 0.35, blue: 0.35, alpha: 1)
        }
    }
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
    /// Draws one element on a plan canvas: wall and ceiling elements as a circle, floor elements as their rotated box.
    static func draw(_ item: PlanItem, layout: PlanLayout, ctx: CGContext, scale k: CGFloat, emphasized: Bool, selected: Bool = false) {
        let color = item.ink.withAlphaComponent(emphasized ? 1 : 0.35)
        let p = layout.pt(item.position.xy)
        ctx.saveGState(); defer { ctx.restoreGState() }
        if item.catalog.mount == .floor {
            let size = item.resolvedSize
            let w = CGFloat(size.x) * layout.s, d = CGFloat(size.y) * layout.s
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: -CGFloat(item.rotation * .pi / 180))
            let rect = CGRect(x: -w / 2, y: -d / 2, width: w, height: d)
            ctx.setFillColor(color.withAlphaComponent(emphasized ? 0.16 : 0.06).cgColor)
            ctx.fill(rect)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth((selected ? 2.4 : 1.3) * k)
            if item.status == .existing { ctx.setLineDash(phase: 0, lengths: [4 * k, 3 * k]) }
            ctx.stroke(rect)
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.rotate(by: CGFloat(item.rotation * .pi / 180))
            label(item.catalog.code, at: .zero, font: .systemFont(ofSize: 8 * k, weight: .bold), color: color, background: false)
            return
        }
        let r: CGFloat = (selected ? 12 : 10) * k
        let rect = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth((selected ? 2.6 : 1.5) * k)
        if item.catalog.mount == .ceiling {
            ctx.fillEllipse(in: rect); ctx.strokeEllipse(in: rect)
            ctx.move(to: CGPoint(x: rect.minX + r * 0.3, y: rect.minY + r * 0.3)); ctx.addLine(to: CGPoint(x: rect.maxX - r * 0.3, y: rect.maxY - r * 0.3))
            ctx.move(to: CGPoint(x: rect.maxX - r * 0.3, y: rect.minY + r * 0.3)); ctx.addLine(to: CGPoint(x: rect.minX + r * 0.3, y: rect.maxY - r * 0.3))
            ctx.setLineWidth(0.6 * k); ctx.strokePath()
        } else {
            ctx.fillEllipse(in: rect); ctx.strokeEllipse(in: rect)
        }
        if item.status == .existing {
            ctx.setLineWidth(0.8 * k)
            ctx.strokeEllipse(in: rect.insetBy(dx: 2.5 * k, dy: 2.5 * k))
        }
        label(item.catalog.code, at: p, font: .systemFont(ofSize: 7 * k, weight: .bold), color: color, background: false)
    }

    static func label(_ text: String, at p: CGPoint, font: UIFont, color: UIColor, background: Bool) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let s = (text as NSString).size(withAttributes: attributes)
        let rect = CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height)
        if background { UIColor.white.withAlphaComponent(0.92).setFill(); UIRectFill(rect.insetBy(dx: -2, dy: -1)) }
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }
}
