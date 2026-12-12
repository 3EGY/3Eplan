import Foundation

/// How a lamp spreads its light: candela by direction, read from its maker's file (IES LM-63 or EULUMDAT .ldt), or made
/// from a beam angle. Directions: `gamma` from straight along the lamp's axis (0, usually down) to the opposite (180),
/// `c` around that axis (0 along the lamp's length).
struct Photometry: Equatable {
    enum Format: String, Codable { case ies, ldt, made }

    var name = ""
    var maker = ""
    var code = ""
    var lamp = ""
    var format = Format.made
    /// Degrees from the axis, rising
    var gamma: [Double]
    /// Degrees around the axis, rising from 0 over a full turn (the last plane before 360); one plane = the same all around
    var planes: [Double]
    /// candela[plane][gamma]
    var candela: [[Double]]
    var watts = 0.0
    var kelvin: Double?
    var cri: Int?
    /// The part that shines, metres: along its length, across, deep
    var length = 0.0
    var width = 0.0
    var height = 0.0

    // MARK: - Reading the curve

    /// Candela in a direction
    func value(plane c: Double, gamma g: Double) -> Double {
        guard let first = gamma.first, let last = gamma.last, g >= first - 1e-6, g <= last + 1e-6, !planes.isEmpty else { return 0 }
        let (i, t) = Self.place(min(max(g, first), last), in: gamma)
        func along(_ p: Int) -> Double {
            let row = candela[p]
            let a = row[i], b = row[min(i + 1, row.count - 1)]
            return a + (b - a) * t
        }
        guard planes.count > 1 else { return along(0) }
        var turn = c.truncatingRemainder(dividingBy: 360)
        if turn < 0 { turn += 360 }
        // Between the last plane and the first one again
        guard turn <= planes[planes.count - 1] else {
            let from = planes[planes.count - 1]
            let t = (turn - from) / max(360 - from, 1e-9)
            return along(planes.count - 1) * (1 - t) + along(0) * t
        }
        let (j, u) = Self.place(turn, in: planes)
        return along(j) * (1 - u) + along(min(j + 1, planes.count - 1)) * u
    }

    /// Candela averaged around the axis
    func mean(gamma g: Double) -> Double {
        guard planes.count > 1 else { return value(plane: 0, gamma: g) }
        var sum = 0.0
        for k in 0..<24 { sum += value(plane: Double(k) * 15, gamma: g) }
        return sum / 24
    }

    private static func place(_ x: Double, in list: [Double]) -> (Int, Double) {
        guard list.count > 1 else { return (0, 0) }
        var lo = 0, hi = list.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if list[mid] <= x { lo = mid } else { hi = mid }
        }
        let span = list[lo + 1] - list[lo]
        let t = span > 1e-9 ? (x - list[lo]) / span : 0
        return (lo, min(max(t, 0), 1))
    }

    /// All the light it gives out
    var lumens: Double {
        var total = 0.0
        for k in 0..<180 {
            let a = Double(k) * .pi / 180, b = Double(k + 1) * .pi / 180
            total += mean(gamma: Double(k) + 0.5) * 2 * .pi * (cos(a) - cos(b))
        }
        return total
    }

    var peak: Double { candela.map { $0.max() ?? 0 }.max() ?? 0 }

    /// Full angle over which it stays above a share of its peak, degrees (360 when it shines all around)
    func spread(_ share: Double) -> Double {
        let top = (0...180).map { mean(gamma: Double($0)) }.max() ?? 0
        guard top > 0 else { return 0 }
        var widest = 0.0
        var g = 0.0
        while g <= 180 {
            if mean(gamma: g) >= top * share - 1e-9 { widest = g }
            g += 0.5
        }
        return widest > 135 ? 360 : min(widest * 2, 360)
    }

    /// Where its light falls to half (beam) and to a tenth (field)
    var beam: Double { spread(0.5) }
    var field: Double { spread(0.1) }

    /// Points of its curve for drawing: candela every 5° in two directions
    struct Curve: Codable, Equatable {
        var gamma: [Double]
        var c0: [Double]
        var c180: [Double]
        var c90: [Double]
        var c270: [Double]
        var peak: Double
    }

    var curve: Curve {
        let angles = (0...36).map { Double($0) * 5 }
        func line(_ c: Double) -> [Double] { angles.map { value(plane: c, gamma: $0) } }
        return Curve(gamma: angles, c0: line(0), c180: line(180), c90: line(90), c270: line(270), peak: peak)
    }

    // MARK: - Made from angles

    /// A lamp with the usual shape of beam: half its light at half the beam angle, a tenth at half the field angle
    static func made(beam: Double, field: Double, shape: LightShape) -> Photometry {
        let angles = (0...72).map { Double($0) * 2.5 }
        let half = min(max(beam, 4), 170) / 2
        let edge = max(min(field, 178) / 2, half * 1.02)
        // I = exp(-ln2 (g / half)^p): p puts a tenth at the field angle
        let p = log(log(10) / log(2)) / log(edge / half)
        func cone(_ g: Double) -> Double {
            guard g < 90 else { return 0 }
            let value = exp(-log(2) * pow(g / half, p))
            // Fades out just before the lamp's own plane
            return value * min(1, (90 - g) / 6)
        }
        let row: [Double] = angles.map { g in
            switch shape {
            case .round: return 1
            case .upDown: return cone(g) + cone(180 - g)
            case .down: return cone(g)
            }
        }
        return Photometry(gamma: angles, planes: [0], candela: [row])
    }
}

// MARK: - Reading files

extension Photometry {
    enum FileError: LocalizedError, Equatable {
        case notPhotometry
        case broken(String)

        var errorDescription: String? {
            switch self {
            case .notPhotometry:
                return tr("This is not a lighting file (.ies or .ldt)", "هذا ليس ملف إضاءة (‎.ies أو ‎.ldt)")
            case .broken(let why):
                return tr("This lighting file can’t be read: ", "تعذّرت قراءة ملف الإضاءة: ") + why
            }
        }
    }

    static let fileExtensions = ["ies", "ldt", "idt"]

    /// Reads a file by what is in it; its name only helps naming the lamp
    static func read(_ data: Data, fileName: String) throws -> Photometry {
        let text = plainText(data)
        var p: Photometry
        if text.contains("TILT=") || text.contains("TILT =") || text.hasPrefix("IESNA") {
            p = try readIES(text)
        } else {
            p = try readLDT(text)
        }
        guard p.peak > 0, p.lumens > 0 else { throw FileError.broken(tr("it gives no light", "لا يحتوي على قيم إضاءة")) }
        if p.name.isEmpty { p.name = baseName(fileName) }
        return p
    }

    static func baseName(_ fileName: String) -> String {
        guard let dot = fileName.lastIndex(of: "."), dot > fileName.startIndex else { return fileName }
        return String(fileName[..<dot])
    }

    /// UTF-8, or the Western alphabet older programs write
    private static func plainText(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        var out = String.UnicodeScalarView()
        for byte in data { out.append(Unicode.Scalar(byte)) }
        return String(out)
    }

    private static func lines(_ text: String) -> [String] {
        var out: [String] = []
        var line = String.UnicodeScalarView()
        var last: Unicode.Scalar = " "
        for ch in text.unicodeScalars {
            if ch == "\n" {
                if last != "\r" { out.append(String(line)); line = String.UnicodeScalarView() }
            } else if ch == "\r" {
                out.append(String(line))
                line = String.UnicodeScalarView()
            } else {
                line.append(ch)
            }
            last = ch
        }
        out.append(String(line))
        return out
    }

    private static func number(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespaces)
        if t.contains(",") { t = t.replacingOccurrences(of: ",", with: ".") }
        if let v = Double(t) { return v.isFinite ? v : nil }
        // "3000K", "36 W"
        let head = String(t.prefix { $0.isNumber || $0 == "." || $0 == "-" || $0 == "+" })
        return Double(head)
    }

    // MARK: IES (LM-63)

    private static func readIES(_ text: String) throws -> Photometry {
        let all = lines(text)
        guard let tiltLine = all.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("TILT") }) else {
            throw FileError.notPhotometry
        }
        var keys: [String: String] = [:]
        for line in all[..<tiltLine] {
            guard let open = line.firstIndex(of: "["), let close = line.firstIndex(of: "]"), open < close else { continue }
            let key = String(line[line.index(after: open)..<close]).uppercased()
            let value = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            if keys[key] == nil, !value.isEmpty { keys[key] = value }
        }
        let tilt = all[tiltLine].replacingOccurrences(of: " ", with: "").uppercased()
        var numbers: [Double] = []
        for line in all[(tiltLine + 1)...] {
            for word in line.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" || $0 == ";" }) {
                guard let v = Double(String(word)) else {
                    // Something that is not a number ends the figures
                    if numbers.count > 20 { break }
                    continue
                }
                numbers.append(v)
            }
        }
        var at = 0
        func next() throws -> Double {
            guard at < numbers.count else { throw FileError.broken(tr("figures are missing", "بيانات ناقصة")) }
            at += 1
            return numbers[at - 1]
        }
        func count(_ v: Double) throws -> Int {
            guard v.isFinite, v >= 1, v < 4000 else { throw FileError.broken(tr("figures are missing", "بيانات ناقصة")) }
            return Int(v)
        }
        if tilt == "TILT=INCLUDE" {
            _ = try next()
            let pairs = try count(next())
            for _ in 0..<(pairs * 2) { _ = try next() }
        }
        // Lamps and their lumens: the candela say it all
        _ = try next()
        _ = try next()
        var multiplier = try next()
        let verticals = try count(next())
        let horizontals = try count(next())
        let type = try next()
        let units = try next()
        let width = try next(), length = try next(), height = try next()
        let ballast = try next()
        let factor = try next()
        let watts = try next()
        if multiplier <= 0 { multiplier = 1 }
        let scale = multiplier * (ballast > 0 ? ballast : 1) * (factor > 0 ? factor : 1)
        var gamma: [Double] = []
        for _ in 0..<verticals { gamma.append(try next()) }
        var around: [Double] = []
        for _ in 0..<horizontals { around.append(try next()) }
        var table: [[Double]] = []
        for _ in 0..<horizontals {
            var row: [Double] = []
            for _ in 0..<verticals { row.append(max(0, try next()) * scale) }
            table.append(row)
        }
        var p: Photometry
        if type == 2 || type == 3 {
            p = fromFloodlight(vertical: gamma, horizontal: around, table: table, typeA: type == 3)
        } else {
            let full = wholeTurn(around, table)
            p = Photometry(gamma: gamma, planes: full.planes, candela: full.rows)
        }
        let unit = units == 1 ? 0.3048 : 1.0
        p.width = abs(width) * unit
        p.length = abs(length) * unit
        p.height = abs(height) * unit
        p.watts = max(0, watts)
        p.format = .ies
        p.name = keys["LUMINAIRE"] ?? keys["LUMCAT"] ?? ""
        p.maker = keys["MANUFAC"] ?? ""
        p.code = keys["LUMCAT"] ?? ""
        p.lamp = keys["LAMP"] ?? keys["LAMPCAT"] ?? ""
        if let k = kelvinIn([keys["COLORTEMP"], keys["LAMP"], keys["LUMINAIRE"], keys["MORE"]]) { p.kelvin = k }
        return p
    }

    /// "3000K" in a text
    private static func kelvinIn(_ texts: [String?]) -> Double? {
        for case let text? in texts {
            let upper = Array(text.uppercased())
            for (i, ch) in upper.enumerated() where ch == "K" {
                var digits = ""
                var j = i - 1
                while j >= 0, upper[j] == " " { j -= 1 }
                while j >= 0, upper[j].isNumber { digits = String(upper[j]) + digits; j -= 1 }
                if let v = Double(digits), v >= 1500, v <= 10000 { return v }
            }
        }
        return nil
    }

    /// Planes over a quarter or half a turn, mirrored to the whole turn
    private static func wholeTurn(_ around: [Double], _ table: [[Double]]) -> (planes: [Double], rows: [[Double]]) {
        guard around.count > 1, let first = around.first, let last = around.last else { return ([0], [table[0]]) }
        var list: [(Double, [Double])] = []
        func add(_ c: Double, _ row: [Double]) {
            var a = c.truncatingRemainder(dividingBy: 360)
            if a < 0 { a += 360 }
            if !list.contains(where: { abs($0.0 - a) < 0.01 }) { list.append((a, row)) }
        }
        for (c, row) in zip(around, table) {
            add(c, row)
            if abs(first) < 0.01, abs(last - 90) < 0.01 {
                add(180 - c, row)
                add(180 + c, row)
                add(360 - c, row)
            } else if abs(first) < 0.01, abs(last - 180) < 0.01 {
                add(360 - c, row)
            } else if abs(first - 90) < 0.01, abs(last - 270) < 0.01 {
                add(180 - c, row)
            }
        }
        list.sort { $0.0 < $1.0 }
        return (list.map(\.0), list.map(\.1))
    }

    /// Floodlight files (types A and B) give angles up-down and left-right of where the lamp points
    private static func fromFloodlight(vertical: [Double], horizontal: [Double], table: [[Double]], typeA: Bool) -> Photometry {
        func at(_ v: Double, _ h: Double) -> Double {
            let vv = (vertical.first ?? 0) >= 0 ? abs(v) : v
            let hh = (horizontal.first ?? 0) >= 0 ? abs(h) : h
            guard let v0 = vertical.first, let v1 = vertical.last, let h0 = horizontal.first, let h1 = horizontal.last,
                  vv >= v0, vv <= v1, horizontal.count == 1 || (hh >= h0 && hh <= h1) else { return 0 }
            let (i, t) = place(vv, in: vertical)
            func along(_ r: Int) -> Double {
                let row = table[r]
                return row[i] * (1 - t) + row[min(i + 1, row.count - 1)] * t
            }
            guard horizontal.count > 1 else { return along(0) }
            let (j, u) = place(hh, in: horizontal)
            return along(j) * (1 - u) + along(min(j + 1, horizontal.count - 1)) * u
        }
        let gamma = (0...36).map { Double($0) * 5 }
        let planes = (0..<24).map { Double($0) * 15 }
        var rows: [[Double]] = []
        for c in planes {
            let ca = c * .pi / 180
            rows.append(gamma.map { g in
                let ga = g * .pi / 180
                let x = sin(ga) * cos(ca), y = sin(ga) * sin(ca), z = cos(ga)
                let deg = 180 / Double.pi
                if typeA { return at(asin(min(max(y, -1), 1)) * deg, atan2(x, z) * deg) }
                return at(atan2(y, z) * deg, asin(min(max(x, -1), 1)) * deg)
            })
        }
        return Photometry(gamma: gamma, planes: planes, candela: rows)
    }

    // MARK: EULUMDAT (.ldt)

    private static func readLDT(_ text: String) throws -> Photometry {
        let all = lines(text)
        guard all.count > 40 else { throw FileError.notPhotometry }
        func num(_ i: Int) -> Double? { i < all.count ? number(all[i]) : nil }
        guard let symmetry = num(2).map({ Int($0) }), (0...4).contains(symmetry),
              let planeCount = num(3).map({ Int($0) }), planeCount >= 1, planeCount <= 721,
              let angleCount = num(5).map({ Int($0) }), angleCount >= 2, angleCount <= 721 else { throw FileError.notPhotometry }
        let sets = max(1, Int(num(25) ?? 1))
        guard sets <= 20 else { throw FileError.notPhotometry }
        // Other sets are other lamps the same luminaire may hold: the first one counts
        var flux = max(0, num(28) ?? 0)
        let watts = max(0, num(31) ?? 0)
        let lampName = all[27].trimmingCharacters(in: .whitespaces)
        var kelvin: Double?
        var cri: Int?
        do {
            let base = 26
            if base + 3 < all.count {
                let t = number(all[base + 3]) ?? 0
                if t >= 1500, t <= 10000 { kelvin = t }
                // "830": true colours of 80 and more, 3000 K
                if t >= 720, t <= 965 { kelvin = t.truncatingRemainder(dividingBy: 100) * 100 }
            }
            if base + 4 < all.count, let v = number(all[base + 4]), v >= 20, v <= 100 { cri = Int(v) }
        }
        if flux <= 0 { flux = 1000 }
        var at = 26 + sets * 6 + 10
        func next() throws -> Double {
            guard at < all.count, let v = number(all[at]) else { throw FileError.broken(tr("figures are missing", "بيانات ناقصة")) }
            at += 1
            return v
        }
        var angles: [Double] = []
        for _ in 0..<planeCount { angles.append(try next()) }
        var gamma: [Double] = []
        for _ in 0..<angleCount { gamma.append(try next()) }
        let stored: [Int]
        switch symmetry {
        case 1: stored = [0]
        case 2: stored = Array(0...(planeCount / 2))
        case 3: stored = (0...(planeCount / 2)).map { (3 * planeCount / 4 + $0) % planeCount }
        case 4: stored = Array(0...(planeCount / 4))
        default: stored = Array(0..<planeCount)
        }
        var rows: [Int: [Double]] = [:]
        for s in stored {
            var row: [Double] = []
            for _ in 0..<angleCount { row.append(max(0, try next()) * flux / 1000) }
            rows[s] = row
        }
        // Every plane, from its mirror image where the file leaves it out
        let step = planeCount > 1 ? 360.0 / Double(planeCount) : 360
        var list: [(Double, [Double])] = []
        for k in 0..<(symmetry == 1 ? 1 : planeCount) {
            let n = planeCount
            let mirrors = [k, (n - k) % n, (n + n / 2 - k) % n, (k + n / 2) % n]
            let useful: [Int]
            switch symmetry {
            case 2: useful = [mirrors[0], mirrors[1]]
            case 3: useful = [mirrors[0], mirrors[2]]
            case 4: useful = mirrors
            default: useful = [k]
            }
            guard let row = useful.compactMap({ rows[$0] }).first else { continue }
            let angle = k < angles.count ? angles[k] : Double(k) * step
            // Here 0 is along the lamp's length; in the file it is across it
            var c = angle - 90
            if symmetry == 1 { c = 0 } else if c < 0 { c += 360 }
            list.append((c, row))
        }
        guard !list.isEmpty else { throw FileError.broken(tr("figures are missing", "بيانات ناقصة")) }
        list.sort { $0.0 < $1.0 }
        // A first plane later than 0 is also the one before the turn closes
        if list.count > 1, list[0].0 > 0.01, let last = list.last { list.insert((0, last.1), at: 0) }
        var p = Photometry(gamma: gamma, planes: list.map(\.0), candela: list.map(\.1))
        p.format = .ldt
        p.maker = all[0].trimmingCharacters(in: .whitespaces)
        p.name = all.count > 8 ? all[8].trimmingCharacters(in: .whitespaces) : ""
        p.code = all.count > 9 ? all[9].trimmingCharacters(in: .whitespaces) : ""
        p.lamp = lampName
        p.watts = watts
        p.kelvin = kelvin
        p.cri = cri
        p.length = (num(15) ?? 0) / 1000
        p.width = (num(16) ?? 0) / 1000
        p.height = (num(14) ?? 0) / 1000
        return p
    }

    // MARK: Writing

    /// The same light as an IES file, for other programs
    func iesText(watts: Double? = nil) -> String {
        func f(_ v: Double) -> String { String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v) }
        func rows(_ list: [Double]) -> String {
            var out = "", line: [String] = []
            for v in list {
                line.append(f(v))
                if line.count == 10 { out += line.joined(separator: " ") + "\r\n"; line = [] }
            }
            if !line.isEmpty { out += line.joined(separator: " ") + "\r\n" }
            return out
        }
        var list = planes, table = candela
        if list.count > 1 { list.append(360); table.append(candela[0]) }
        var out = "IESNA:LM-63-2002\r\n[TEST] 3Eplan\r\n[MANUFAC] \(maker)\r\n[LUMCAT] \(code)\r\n[LUMINAIRE] \(name)\r\n[LAMP] \(lamp)\r\nTILT=NONE\r\n"
        out += "1 \(f(lumens)) 1 \(gamma.count) \(list.count) 1 2 \(f(width)) \(f(length)) \(f(height))\r\n"
        out += "1 1 \(f(watts ?? self.watts))\r\n"
        out += rows(gamma)
        out += rows(list)
        for row in table { out += rows(row) }
        return out
    }
}

// MARK: - Ready for lighting a scene

/// Candela for one lumen, in every direction on an even grid: quick to look up
struct LightTable {
    /// Around the axis: 1 (the same all around) or 36 planes, 10° apart
    let planeCount: Int
    /// From the axis: 91 angles, 2° apart
    static let angleCount = 91
    let values: [Float]

    init(_ p: Photometry) {
        let total = max(p.lumens, 1e-6)
        let n = p.planes.count > 1 ? 36 : 1
        var out: [Float] = []
        out.reserveCapacity(n * Self.angleCount)
        for c in 0..<n {
            for g in 0..<Self.angleCount { out.append(Float(p.value(plane: Double(c) * 10, gamma: Double(g) * 2) / total)) }
        }
        planeCount = n
        values = out
    }
}
