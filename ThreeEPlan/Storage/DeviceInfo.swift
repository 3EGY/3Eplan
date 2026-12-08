import Foundation
import UIKit

/// Device and app version written into exported project metadata.
enum DeviceInfo {
    static var model: String {
        var info = utsname()
        uname(&info)
        let machine = Mirror(reflecting: info.machine).children.reduce(into: "") { acc, el in
            guard let v = el.value as? Int8, v != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(v))))
        }
        return "\(machine) / iOS \(UIDevice.current.systemVersion)"
    }

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }
}
