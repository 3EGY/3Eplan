import ARKit
import AVFoundation
import SwiftUI
import UIKit

// MARK: - Keeping the screen on

/// When the phone may not dim and lock the screen
enum KeepAwake: String, CaseIterable, Identifiable {
    /// The phone's own auto-lock
    case off
    /// While scanning and while the camera records elements
    case camera
    /// Whenever 3Eplan is open
    case always

    static let key = "screen.keepAwake"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return tr("Off (phone’s auto-lock)", "إيقاف (القفل التلقائي للهاتف)")
        case .camera: return tr("While scanning and using the camera", "أثناء المسح واستخدام الكاميرا")
        case .always: return tr("Always while 3Eplan is open", "دائمًا طالما 3Eplan مفتوح")
        }
    }

    static var current: KeepAwake {
        KeepAwake(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .camera
    }
}

/// Turns the phone's idle timer off and on as the setting and the open camera screens ask
@MainActor
final class ScreenAwake {
    static let shared = ScreenAwake()
    private var cameraScreens = 0

    func cameraOpened() {
        cameraScreens += 1
        apply()
    }

    func cameraClosed() {
        cameraScreens = max(0, cameraScreens - 1)
        apply()
    }

    func apply() {
        let mode = KeepAwake.current
        UIApplication.shared.isIdleTimerDisabled = mode == .always || (mode == .camera && cameraScreens > 0)
    }
}

extension View {
    /// While this camera screen is shown the screen stays on (as the setting says)
    func keepsScreenAwake() -> some View {
        onAppear { ScreenAwake.shared.cameraOpened() }
            .onDisappear { ScreenAwake.shared.cameraClosed() }
    }
}

// MARK: - Torch

enum TorchMode: String, CaseIterable, Identifiable {
    case off, on, auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return tr("Off", "إيقاف")
        case .on: return tr("On", "تشغيل")
        case .auto: return tr("Automatic (in the dark)", "تلقائي (في الظلام)")
        }
    }

    var short: String {
        switch self {
        case .off: return tr("Torch off", "الكشاف مطفأ")
        case .on: return tr("Torch on", "الكشاف يعمل")
        case .auto: return tr("Torch automatic", "الكشاف تلقائي")
        }
    }
}

/// The phone's torch while the camera scans or records: off, on, or on by itself when the room is dark.
/// Camera screens attach the frames they see; the last one attached is followed.
@MainActor
final class TorchController: ObservableObject {
    static let shared = TorchController()
    static let key = "camera.torch"

    @Published var mode: TorchMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.key)
            dark = 0
            bright = 0
            tick()
        }
    }
    /// Whether the torch is lit now
    @Published private(set) var lit = false
    /// The phone is hot (or the scan rests to cool down): the torch stays off whatever the mode
    @Published var heatBlocked = false {
        didSet { if heatBlocked != oldValue { tick() } }
    }
    let available: Bool

    private var sources: [(id: UUID, frame: () -> ARFrame?)] = []
    private var timer: Timer?
    private var dark = 0
    private var bright = 0

    private init() {
        mode = TorchMode(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .off
        available = Self.device?.hasTorch ?? false
    }

    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video)
    }

    /// A camera screen opened: the torch follows the setting while it is shown
    func attach(_ frame: @escaping () -> ARFrame?) -> UUID {
        let id = UUID()
        sources.append((id, frame))
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                Task { @MainActor in TorchController.shared.tick() }
            }
        }
        tick()
        return id
    }

    func detach(_ id: UUID) {
        sources.removeAll { $0.id == id }
        guard sources.isEmpty else { return }
        timer?.invalidate()
        timer = nil
        set(false)
    }

    func cycle() {
        switch mode {
        case .off: mode = .on
        case .on: mode = .auto
        case .auto: mode = .off
        }
    }

    private func tick() {
        guard !sources.isEmpty else { return }
        if heatBlocked {
            set(false)
            return
        }
        switch mode {
        case .off:
            set(false)
        case .on:
            set(true)
        case .auto:
            guard let frame = sources.last?.frame(), let reading = Self.brightness(frame) else { return }
            if lit {
                bright = reading.bright ? bright + 1 : 0
                // Seen bright for a few seconds even with the torch on: there is enough light
                if bright >= 4 {
                    bright = 0
                    set(false)
                } else {
                    set(true)
                }
            } else {
                dark = reading.dark ? dark + 1 : 0
                if dark >= 2 {
                    dark = 0
                    set(true)
                } else {
                    set(false)
                }
            }
        }
    }

    /// Whether the picture is dark, or bright enough without the torch. Uses ARKit's light estimate when it has one,
    /// otherwise the brightness of the camera picture.
    private static func brightness(_ frame: ARFrame) -> (dark: Bool, bright: Bool)? {
        if let estimate = frame.lightEstimate {
            let lumens = Double(estimate.ambientIntensity)
            return (lumens < 250, lumens > 900)
        }
        guard let luma = averageLuma(frame.capturedImage) else { return nil }
        return (luma < 0.16, luma > 0.5)
    }

    /// Mean of the luma plane (0…1), sampled on a coarse grid
    private static func averageLuma(_ buffer: CVPixelBuffer) -> Double? {
        guard CVPixelBufferGetPlaneCount(buffer) >= 1 else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        guard width > 0, height > 0 else { return nil }
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var total = 0
        var count = 0
        let stepX = max(1, width / 32)
        let stepY = max(1, height / 24)
        var y = stepY / 2
        while y < height {
            var x = stepX / 2
            while x < width {
                total += Int(pixels[y * row + x])
                count += 1
                x += stepX
            }
            y += stepY
        }
        return count > 0 ? Double(total) / Double(count) / 255 : nil
    }

    private func set(_ on: Bool) {
        if lit != on { lit = on }
        guard available, let device = Self.device else { return }
        let wanted: AVCaptureDevice.TorchMode = on ? .on : .off
        guard device.torchMode != wanted, device.isTorchModeSupported(wanted) else { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if on {
            try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
        } else {
            device.torchMode = .off
        }
    }
}

/// Round torch button for camera screens: off → on → automatic
struct TorchButton: View {
    @ObservedObject var torch = TorchController.shared
    @State private var showName = false

    var body: some View {
        Button {
            torch.cycle()
            showName = true
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                showName = false
            }
        } label: {
            Image(systemName: torch.lit ? "flashlight.on.fill" : "flashlight.off.fill")
                .font(.headline)
                .foregroundStyle(torch.lit ? Color.black : Color.primary)
                .frame(width: 40, height: 40)
                .background(torch.lit ? AnyShapeStyle(Color.yellow) : AnyShapeStyle(Material.ultraThinMaterial), in: Circle())
                .overlay(alignment: .topTrailing) {
                    if torch.heatBlocked && torch.mode != .off {
                        Image(systemName: "thermometer.high")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Color.orange, in: Circle())
                            .offset(x: 3, y: -3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if torch.mode == .auto {
                        Text(verbatim: "A")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Color.accentColor, in: Circle())
                            .offset(x: 3, y: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!torch.available)
        .opacity(torch.available ? 1 : 0.4)
        .overlay(alignment: .bottom) {
            if showName {
                Text(torch.heatBlocked && torch.mode != .off ? tr("Off while the phone is hot", "مطفأ حتى يبرد الجهاز") : torch.mode.short)
                    .font(.caption2.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .offset(y: 30)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showName)
        .accessibilityLabel(torch.mode.short)
    }
}
