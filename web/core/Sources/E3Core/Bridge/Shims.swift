import FoundationEssentials
import WASILibc

// The few parts of the full Foundation the core uses, in small versions, so the .wasm carries no ICU tables.

/// What the page tells the core at start: the language and the clock
enum WebHost {
    nonisolated(unsafe) static var language = "ar"
    /// Minutes east of UTC, for the dates printed in files
    nonisolated(unsafe) static var minutesFromUTC = 0
    /// Translations of the app's string table in the current language
    nonisolated(unsafe) static var strings: [String: String] = [:]
}

enum DeviceInfo {
    nonisolated(unsafe) static var model = "Web"
    nonisolated(unsafe) static var appVersion = "1"
}

struct Bundle {
    static let main = Bundle()
    var preferredLocalizations: [String] { [WebHost.language] }
}

extension String {
    /// The app's string table (Localizable.xcstrings), sent by the page
    init(localized key: String) { self = WebHost.strings[key] ?? key }
}

enum RoomName {
    static var living: String { String(localized: "Living room") }
    static var masterBedroom: String { String(localized: "Master bedroom") }
    static var bathroom: String { String(localized: "Bathroom") }
}

// MARK: - Trimming

struct CharacterSet {
    let contains: (Unicode.Scalar) -> Bool
    static var whitespaces: CharacterSet {
        CharacterSet { $0 == "\t" || $0.properties.generalCategory == .spaceSeparator }
    }
    static var whitespacesAndNewlines: CharacterSet {
        CharacterSet { $0.properties.isWhitespace }
    }
}

extension StringProtocol {
    func trimmingCharacters(in set: CharacterSet) -> String {
        let scalars = Array(self.unicodeScalars)
        var lo = 0, hi = scalars.count
        while lo < hi, set.contains(scalars[lo]) { lo += 1 }
        while hi > lo, set.contains(scalars[hi - 1]) { hi -= 1 }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[lo..<hi])
        return String(view)
    }
}

extension String {
    func replacingOccurrences(of target: String, with replacement: String) -> String {
        guard !target.isEmpty else { return self }
        let source = Array(self.utf8), find = Array(target.utf8), put = Array(replacement.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(source.count)
        var i = 0
        while i < source.count {
            if source[i] == find[0], i + find.count <= source.count, source[i..<(i + find.count)].elementsEqual(find) {
                out += put
                i += find.count
            } else {
                out.append(source[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    func components(separatedBy separator: String) -> [String] {
        let source = Array(self.utf8), find = Array(separator.utf8)
        guard !find.isEmpty else { return [self] }
        var parts: [String] = []
        var start = 0, i = 0
        while i < source.count {
            if source[i] == find[0], i + find.count <= source.count, source[i..<(i + find.count)].elementsEqual(find) {
                parts.append(String(decoding: source[start..<i], as: UTF8.self))
                i += find.count
                start = i
            } else {
                i += 1
            }
        }
        parts.append(String(decoding: source[start..<source.count], as: UTF8.self))
        return parts
    }
}

// MARK: - String(format:)

extension String {
    init(format: String, _ arguments: CVarArg...) { self = TextFormat.apply(format, arguments) }
    init(format: String, locale: Locale?, _ arguments: CVarArg...) { self = TextFormat.apply(format, arguments) }
}

/// The printf patterns the core uses: %@ %d %i %u %x %X %f %g with width, zero padding and precision
enum TextFormat {
    static func apply(_ format: String, _ arguments: [CVarArg]) -> String {
        var out = ""
        var next = 0
        let chars = Array(format)
        var i = 0
        while i < chars.count {
            guard chars[i] == "%" else { out.append(chars[i]); i += 1; continue }
            i += 1
            guard i < chars.count else { break }
            if chars[i] == "%" { out.append("%"); i += 1; continue }
            var zero = false, plus = false, left = false
            while i < chars.count, "0+-".contains(chars[i]) {
                if chars[i] == "0" { zero = true } else if chars[i] == "+" { plus = true } else { left = true }
                i += 1
            }
            var width = 0
            while i < chars.count, let n = chars[i].wholeNumberValue { width = width * 10 + n; i += 1 }
            var precision = -1
            if i < chars.count, chars[i] == "." {
                i += 1
                precision = 0
                while i < chars.count, let n = chars[i].wholeNumberValue { precision = precision * 10 + n; i += 1 }
            }
            while i < chars.count, chars[i] == "l" { i += 1 }
            guard i < chars.count else { break }
            let kind = chars[i]
            i += 1
            guard next < arguments.count else { continue }
            let value: Any = arguments[next]
            next += 1
            var text: String
            switch kind {
            case "@", "s": text = String(describing: value)
            case "d", "i", "u": text = String(integer(value)); if plus, integer(value) >= 0 { text = "+" + text }
            case "x": text = String(integer(value), radix: 16)
            case "X": text = String(integer(value), radix: 16, uppercase: true)
            case "g", "G": text = general(double(value), digits: precision < 0 ? 6 : max(1, precision))
            default:
                text = fixed(double(value), digits: precision < 0 ? 6 : precision)
                if plus, double(value) >= 0 { text = "+" + text }
            }
            let missing = width - text.count
            if missing > 0 {
                if left {
                    text += String(repeating: " ", count: missing)
                } else if zero {
                    let sign = text.hasPrefix("-") || text.hasPrefix("+")
                    let head = sign ? String(text.prefix(1)) : ""
                    text = head + String(repeating: "0", count: missing) + (sign ? String(text.dropFirst()) : text)
                } else {
                    text = String(repeating: " ", count: missing) + text
                }
            }
            out += text
        }
        return out
    }

    private static func integer(_ v: Any) -> Int {
        if let n = v as? Int { return n }
        if let n = v as? any BinaryInteger { return Int(truncatingIfNeeded: n) }
        if let d = v as? Double { return Int(d) }
        return 0
    }

    private static func double(_ v: Any) -> Double {
        if let d = v as? Double { return d }
        if let f = v as? Float { return Double(f) }
        return Double(integer(v))
    }

    static func fixed(_ v: Double, digits: Int) -> String {
        guard v.isFinite else { return v.isNaN ? "nan" : v < 0 ? "-inf" : "inf" }
        var scale = 1.0
        for _ in 0..<digits { scale *= 10 }
        let scaled = (abs(v) * scale).rounded(.toNearestOrEven)
        guard scaled < 9e15 else { return String(v) }
        let n = Int(scaled)
        let negative = v < 0 && n != 0
        let unit = Int(scale)
        var text = String(n / unit)
        if digits > 0 {
            let fraction = String(n % unit)
            text += "." + String(repeating: "0", count: digits - fraction.count) + fraction
        }
        return negative ? "-" + text : text
    }

    private static func general(_ v: Double, digits: Int) -> String {
        guard v.isFinite, v != 0 else { return v == 0 ? "0" : String(v) }
        let exponent = Int(log10(abs(v)).rounded(.down))
        if exponent < -5 || exponent >= digits { return String(v) }
        var text = fixed(v, digits: max(0, digits - 1 - exponent))
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text
    }
}

// MARK: - Dates

/// Year, month, day, hour, minute, second at a number of seconds since 1970 (proleptic Gregorian)
struct CivilTime {
    var year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int

    init(secondsSince1970 t: Int) {
        let days = t >= 0 ? t / 86400 : (t - 86399) / 86400
        let rest = t - days * 86400
        hour = rest / 3600
        minute = rest / 60 % 60
        second = rest % 60
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        day = doy - (153 * mp + 2) / 5 + 1
        month = mp < 10 ? mp + 3 : mp - 9
        year = yoe + era * 400 + (month <= 2 ? 1 : 0)
    }
}

/// Dates as "yyyy-MM-dd HH:mm", the only pattern the core prints
final class DateFormatter {
    var locale: Locale?
    var calendar: Calendar?
    var timeZone: TimeZone?
    var dateFormat = "yyyy-MM-dd HH:mm"

    func string(from date: Date) -> String {
        let c = CivilTime(secondsSince1970: Int(date.timeIntervalSince1970.rounded(.down)) + WebHost.minutesFromUTC * 60)
        return String(format: "%04d-%02d-%02d %02d:%02d", c.year, c.month, c.day, c.hour, c.minute)
    }
}

/// ISO 8601 in the visitor's time, or in UTC when a time zone of 0 is asked for
final class ISO8601DateFormatter {
    var timeZone: TimeZone?

    func string(from date: Date) -> String {
        let utc = timeZone != nil && timeZone != TimeZone.current
        let minutes = utc ? 0 : WebHost.minutesFromUTC
        let c = CivilTime(secondsSince1970: Int(date.timeIntervalSince1970.rounded(.down)) + minutes * 60)
        let base = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year, c.month, c.day, c.hour, c.minute, c.second)
        if minutes == 0 { return base + "Z" }
        return base + (minutes < 0 ? "-" : "+") + String(format: "%02d:%02d", abs(minutes) / 60, abs(minutes) % 60)
    }
}

// MARK: - JSONSerialization (writing)

enum JSONSerialization {
    struct WritingOptions: OptionSet {
        let rawValue: Int
        static let sortedKeys = WritingOptions(rawValue: 1)
    }

    static func data(withJSONObject object: Any, options: WritingOptions = []) throws -> Data {
        var out: [UInt8] = []
        write(object, &out)
        return Data(out)
    }

    private static func write(_ v: Any, _ out: inout [UInt8]) {
        switch v {
        case let s as String: string(s, &out)
        case let b as Bool: out += Array((b ? "true" : "false").utf8)
        case let n as Int: out += Array(String(n).utf8)
        case let d as Double:
            let text = d.isFinite ? (d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d)) : "0"
            out += Array(text.utf8)
        case let list as [Any]:
            out.append(UInt8(ascii: "["))
            for (i, item) in list.enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                write(item, &out)
            }
            out.append(UInt8(ascii: "]"))
        case let map as [String: Any]:
            out.append(UInt8(ascii: "{"))
            for (i, key) in map.keys.sorted().enumerated() {
                if i > 0 { out.append(UInt8(ascii: ",")) }
                string(key, &out)
                out.append(UInt8(ascii: ":"))
                write(map[key]!, &out)
            }
            out.append(UInt8(ascii: "}"))
        default: string(String(describing: v), &out)
        }
    }

    private static func string(_ s: String, _ out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        for b in s.utf8 {
            switch b {
            case UInt8(ascii: "\""): out += Array("\\\"".utf8)
            case UInt8(ascii: "\\"): out += Array("\\\\".utf8)
            case 0x0A: out += Array("\\n".utf8)
            case 0x0D: out += Array("\\r".utf8)
            case 0x09: out += Array("\\t".utf8)
            case 0..<0x20: out += Array(("\\u" + String(format: "%04x", Int(b))).utf8)
            default: out.append(b)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}
