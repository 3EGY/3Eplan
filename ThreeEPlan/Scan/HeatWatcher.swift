import SwiftUI
import UIKit

extension HeatLevel {
    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .normal
        case .fair: self = .warm
        case .serious: self = .hot
        case .critical: self = .critical
        @unknown default: self = .hot
        }
    }

    /// Read straight from iOS, from any thread
    static var now: HeatLevel { HeatLevel(ProcessInfo.processInfo.thermalState) }

    var color: Color {
        switch self {
        case .normal: return .green
        case .warm: return .yellow
        case .hot: return .orange
        case .critical: return .red
        }
    }

    var icon: String {
        switch self {
        case .normal: return "thermometer.low"
        case .warm: return "thermometer.medium"
        case .hot, .critical: return "thermometer.high"
        }
    }
}

/// Follows how warm the phone is, Low Power Mode and charging, and while a camera screen is open eases off as the
/// cooling settings say: dims the screen (darkest while the scan rests) and keeps the torch off when hot.
@MainActor
final class HeatWatcher: ObservableObject {
    static let shared = HeatWatcher()

    @Published private(set) var level: HeatLevel = .now
    @Published private(set) var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Published private(set) var charging = false
    /// The scan is resting to cool down: the screen goes as dark as it can be read
    @Published var resting = false {
        didSet { apply() }
    }

    private var screens = 0
    private var savedBrightness: CGFloat?
    private var appActive = true
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange,
                                          UIDevice.batteryStateDidChangeNotification]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in HeatWatcher.shared.refresh() }
            })
        }
        refresh()
    }

    var settings: CoolScanSettings { CoolScanSettings.load() }

    var decision: CoolScanDecision {
        CoolScan.decide(level, lowPower: lowPower, charging: charging, settings: settings)
    }

    func refresh() {
        level = .now
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let battery = UIDevice.current.batteryState
        charging = battery == .charging || battery == .full
        apply()
    }

    /// A camera screen opened or closed
    func cameraOpened() {
        screens += 1
        UIDevice.current.isBatteryMonitoringEnabled = true
        refresh()
    }

    func cameraClosed() {
        screens = max(0, screens - 1)
        if screens == 0 {
            resting = false
            UIDevice.current.isBatteryMonitoringEnabled = false
        }
        apply()
    }

    /// The app went to the background or came back: the phone's own brightness comes back while 3Eplan is away
    func appBecame(active: Bool) {
        appActive = active
        if active { refresh() } else { restoreBrightness() }
    }

    func apply() {
        let d = decision
        TorchController.shared.heatBlocked = screens > 0 && (d.torchBlocked || resting)
        guard screens > 0, appActive else {
            restoreBrightness()
            return
        }
        let target: Double? = resting ? 0.08 : d.dimTo
        guard let target, let screen = Self.screen else {
            restoreBrightness()
            return
        }
        if savedBrightness == nil { savedBrightness = screen.brightness }
        let wanted = CGFloat(target)
        // Only ever darker than the user's own brightness
        let limit = min(wanted, savedBrightness ?? wanted)
        if abs(screen.brightness - limit) > 0.01 { screen.brightness = limit }
    }

    private func restoreBrightness() {
        guard let saved = savedBrightness else { return }
        savedBrightness = nil
        Self.screen?.brightness = saved
    }

    private static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
    }
}

extension View {
    /// While this camera screen is shown, cooling and power saving work as the settings say
    func coolsWhileOpen() -> some View {
        modifier(CoolsWhileOpen())
    }
}

private struct CoolsWhileOpen: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { HeatWatcher.shared.cameraOpened() }
            .onDisappear { HeatWatcher.shared.cameraClosed() }
            .onChange(of: scenePhase) { _, phase in HeatWatcher.shared.appBecame(active: phase == .active) }
    }
}

/// The phone's warmth on the camera screens: a thermometer in green, yellow, orange or red; tap for what is eased off
struct HeatChip: View {
    @ObservedObject private var heat = HeatWatcher.shared
    @State private var explain = false

    var body: some View {
        let d = heat.decision
        Button {
            explain = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: heat.level.icon)
                if d.active { Image(systemName: "leaf.fill").font(.caption2) }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(heat.level.color)
            .frame(minWidth: 40, minHeight: 40)
            .padding(.horizontal, d.active ? 6 : 0)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .accessibilityLabel(tr("Phone temperature: \(heat.level.title)", "حرارة الجهاز: \(heat.level.title)"))
        .alert(tr("Phone temperature: \(heat.level.title)", "حرارة الجهاز: \(heat.level.title)"), isPresented: $explain) {
            Button(tr("OK", "حسنًا")) {}
        } message: {
            Text(explanation(d))
        }
    }

    private func explanation(_ d: CoolScanDecision) -> String {
        var lines: [String] = []
        if heat.settings.mode == .off {
            lines.append(tr("Cooling and power saving is off (Settings).", "التبريد وتوفير الطاقة متوقف (الإعدادات)."))
        } else if d.active {
            lines.append(tr("Cooling and power saving is easing off now:", "التبريد وتوفير الطاقة يعمل الآن:"))
            if d.dimTo != nil { lines.append(tr("• dimmer screen", "• شاشة أخفت")) }
            if d.photoInterval > 0.4 { lines.append(d.photosPaused ? tr("• automatic photos paused", "• الصور التلقائية متوقفة")
                                                                      : tr("• fewer automatic photos", "• صور تلقائية أقل")) }
            if d.torchBlocked { lines.append(tr("• torch off", "• الكشاف مطفأ")) }
            if heat.settings.lightPreview { lines.append(tr("• light preview from the next room", "• معاينة خفيفة من الغرفة التالية")) }
            if d.finishRoomSoon { lines.append(tr("• finish this room: the scan then rests until the phone cools", "• أنهِ هذه الغرفة: بعدها يستريح المسح حتى يبرد الجهاز")) }
            if d.stopNow { lines.append(tr("• the room is finished and the scan rests now", "• تُنهى الغرفة ويستريح المسح الآن")) }
        } else {
            lines.append(tr("Cool enough: nothing is eased off.", "الحرارة مناسبة: لا شيء مُخفَّف."))
        }
        if heat.lowPower { lines.append(tr("Low Power Mode is on.", "وضع الطاقة المنخفضة مفعّل.")) }
        if heat.charging { lines.append(tr("Charging while scanning warms the phone.", "الشحن أثناء المسح يرفع حرارة الجهاز.")) }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Settings

/// Settings › Cooling and power saving
struct CoolScanSettingsSection: View {
    @AppStorage(CoolScanSettings.Key.mode) private var mode: CoolScanMode = .auto
    @AppStorage(CoolScanSettings.Key.lightPreview) private var lightPreview = true
    @AppStorage(CoolScanSettings.Key.dimScreen) private var dimScreen = true
    @AppStorage(CoolScanSettings.Key.dimLevel) private var dimLevel = 0.4
    @AppStorage(CoolScanSettings.Key.autoPause) private var autoPause = true
    @AppStorage(CoolScanSettings.Key.torchOff) private var torchOff = true
    @AppStorage(CoolScanSettings.Key.fewerPhotos) private var fewerPhotos = true
    @AppStorage(CoolScanSettings.Key.chargingWarning) private var chargingWarning = true
    @ObservedObject private var heat = HeatWatcher.shared

    var body: some View {
        Section {
            Picker(tr("Cooling and power saving", "التبريد وتوفير الطاقة"), selection: $mode) {
                ForEach(CoolScanMode.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: mode) { _, _ in heat.apply() }
            if mode != .off {
                Toggle(tr("Light preview while scanning", "معاينة خفيفة أثناء المسح"), isOn: $lightPreview)
                Toggle(tr("Dim the screen", "خفض سطوع الشاشة"), isOn: $dimScreen)
                    .onChange(of: dimScreen) { _, _ in heat.apply() }
                if dimScreen {
                    HStack {
                        Image(systemName: "sun.min")
                        Slider(value: $dimLevel, in: 0.15...0.8, step: 0.05)
                        Text(verbatim: "\(Int((dimLevel * 100).rounded()))%").monospacedDigit().frame(width: 44)
                    }
                    .onChange(of: dimLevel) { _, _ in heat.apply() }
                }
                Toggle(tr("Rest the scan when the phone is hot", "إيقاف المسح للتبريد عند السخونة"), isOn: $autoPause)
                Toggle(tr("Torch off when hot", "إطفاء الكشاف عند السخونة"), isOn: $torchOff)
                    .onChange(of: torchOff) { _, _ in heat.apply() }
                Toggle(tr("Fewer automatic photos", "صور تلقائية أقل"), isOn: $fewerPhotos)
                Toggle(tr("Warn when charging while scanning", "تنبيه عند الشحن أثناء المسح"), isOn: $chargingWarning)
            }
            LabeledContent(tr("Phone temperature now", "حرارة الجهاز الآن")) {
                Label(heat.level.title, systemImage: heat.level.icon).foregroundStyle(heat.level.color)
            }
            if heat.lowPower {
                Label(tr("Low Power Mode is on", "وضع الطاقة المنخفضة مفعّل"), systemImage: "battery.25")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(tr("Cooling and power saving", "التبريد وتوفير الطاقة"))
        } footer: {
            Text(tr("For scanning and the camera. Light preview: a 2D sketch of the room and a 30 fps camera instead of the live 3D model, the biggest saving. When the phone is hot the scan asks you to finish the room, saves it and rests with the camera and depth sensor off until the phone cools, then finds the room again and goes on; when too hot it does this at once, before iOS turns the camera off. The depth sensor’s own power can’t be changed by any app. Also helps: no case, out of the sun, not charging.",
                    "للمسح والكاميرا. المعاينة الخفيفة: رسم ثنائي الأبعاد للغرفة وكاميرا 30 إطارًا بدل المجسم الحي، وهي أكبر توفير. عند سخونة الجهاز يطلب المسح إنهاء الغرفة، ويحفظها ويستريح والكاميرا وحساس العمق متوقفان حتى يبرد الجهاز، ثم يتعرّف على الغرفة ويكمل؛ وعند الحرارة الحرجة يفعل ذلك فورًا قبل أن يوقف iOS الكاميرا. قوة حساس العمق نفسها لا يستطيع أي تطبيق تغييرها. ويساعد أيضًا: إزالة الجراب، والبعد عن الشمس، وعدم الشحن."))
        }
    }
}
