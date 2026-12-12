import Foundation

/// Trade settings (default heights and placement rules), saved on the device and shared by all projects.
final class SettingsStore: ObservableObject {
    private static let key = "tradeSettings.v1"

    @Published var settings: TradeSettings {
        didSet {
            TradeLook.current = settings.look
            save()
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(TradeSettings.self, from: data) {
            settings = saved
        } else {
            settings = TradeSettings()
        }
        TradeLook.current = settings.look
    }

    func reset() { settings = TradeSettings() }

    /// The saved settings, for code that runs outside the views (exports).
    static var current: TradeSettings {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(TradeSettings.self, from: $0) } ?? TradeSettings()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
