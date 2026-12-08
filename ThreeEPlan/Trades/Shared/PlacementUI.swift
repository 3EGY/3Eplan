import SwiftUI

/// A placement waiting for the user's answer to a rule question.
struct PendingPlacement: Identifiable {
    let id = UUID()
    var draft: PlacementDraft
    var question: PlacementQuestion
}

struct ToastMessage: Equatable, Identifiable {
    let id = UUID()
    var text: String
    var isError = false
}

/// Asks the rule questions (door rule, socket beside / below a switch) and hands the final draft back.
struct PlacementDialogs: ViewModifier {
    @Binding var pending: PendingPlacement?
    let plan: FloorPlanData
    let design: TradeDesign
    let settings: TradeSettings
    let place: (PlacementDraft) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                   titleVisibility: .visible, presenting: pending) { p in
            switch p.question {
            case .nearDoor:
                Button(tr("Set \(Units.cm(settings.electrical.doorOffset)) cm from the door (handle side)",
                          "اضبطه على بُعد \(Units.cm(settings.electrical.doorOffset)) سم من الباب (جهة المقبض)")) { answerDoor(p, snap: true) }
                Button(tr("Keep where I tapped", "اتركه حيث ضغطت")) { answerDoor(p, snap: false) }
            case .socketNearSwitch(let switchId, _):
                let shift = Units.cm(settings.electrical.socketShift)
                Button(tr("Shift right \(shift) cm", "إزاحة يمين \(shift) سم")) { answerSocket(p, .shiftRight, switchId) }
                Button(tr("Shift left \(shift) cm", "إزاحة يسار \(shift) سم")) { answerSocket(p, .shiftLeft, switchId) }
                Button(tr("Below the switch at \(Units.cm(settings.electrical.socketBelowHeight)) cm",
                          "أسفل المفتاح على ارتفاع \(Units.cm(settings.electrical.socketBelowHeight)) سم")) { answerSocket(p, .below, switchId) }
                Button(tr("Keep where I tapped", "اتركها حيث ضغطت")) { answerSocket(p, .keep, switchId) }
            }
            Button(tr("Cancel", "إلغاء الإضافة"), role: .cancel) { pending = nil }
        } message: { p in
            Text(message(p))
        }
    }

    private var title: String {
        switch pending?.question {
        case .nearDoor: return tr("The switch is near a door", "المفتاح قريب من باب")
        case .socketNearSwitch: return tr("The socket is at a switch", "البريزة في مكان مفتاح")
        case nil: return ""
        }
    }

    private func message(_ p: PendingPlacement) -> String {
        switch p.question {
        case .nearDoor(_, let distance, _):
            return tr("It is \(Units.cm(distance)) cm from the door edge.", "المسافة الحالية من حافة الباب \(Units.cm(distance)) سم.")
        case .socketNearSwitch(let id, let distance):
            let name = design.item(id)?.catalog.title ?? tr("switch", "المفتاح")
            return tr("It is \(Units.cm(distance)) cm from the \(name). Where should it go?",
                      "تبعد \(Units.cm(distance)) سم عن \(name). أين تريد وضعها؟")
        }
    }

    private func answerDoor(_ p: PendingPlacement, snap: Bool) {
        guard let wall = plan.wall(p.draft.wallId) else { pending = nil; return }
        let (next, question) = PlacementEngine.answerDoor(p.draft, snap: snap, question: p.question, wall: wall, design: design, settings: settings)
        pending = nil
        if let question {
            // Present the next question after this dialog has closed
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { pending = PendingPlacement(draft: next, question: question) }
        } else {
            place(next)
        }
    }

    private func answerSocket(_ p: PendingPlacement, _ action: SocketNearSwitchAction, _ switchId: UUID) {
        pending = nil
        guard let wall = plan.wall(p.draft.wallId), let sw = design.item(switchId) else { place(p.draft); return }
        place(PlacementEngine.answerSocket(p.draft, action: action, switchItem: sw, wall: wall, settings: settings))
    }
}

extension View {
    func placementDialogs(pending: Binding<PendingPlacement?>, plan: FloorPlanData, design: TradeDesign, settings: TradeSettings,
                          place: @escaping (PlacementDraft) -> Void) -> some View {
        modifier(PlacementDialogs(pending: pending, plan: plan, design: design, settings: settings, place: place))
    }

    /// Shows a toast at the top for a few seconds.
    func toast(_ message: Binding<ToastMessage?>) -> some View {
        overlay(alignment: .top) {
            if let m = message.wrappedValue {
                ToastView(text: m.text, isError: m.isError)
                    .padding(.top, 8).padding(.horizontal)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: m.id) {
                        try? await Task.sleep(for: .seconds(m.isError ? 4 : 3))
                        withAnimation { if message.wrappedValue?.id == m.id { message.wrappedValue = nil } }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: message.wrappedValue)
    }
}

enum PlacementText {
    static func added(_ item: PlanItem, notes: [String]) -> String {
        if item.status == .existing {
            return tr("\(item.catalog.title) recorded as found (\(item.code))", "تم تسجيل \(item.catalog.title) كما هو (\(item.code))")
        }
        let base = tr("\(item.catalog.title) added (\(item.code))", "تمت إضافة \(item.catalog.title) (\(item.code))")
        return notes.isEmpty ? base : base + " · " + notes.joined(separator: " · ")
    }
}
