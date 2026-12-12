import Foundation
#if canImport(Compression)
import Compression
#endif

/// ZIP archives (stored and deflate, UTF-8 names), written and read without other libraries.
/// The 3EQTO project file is one of these.
enum ZipArchive {
    struct Entry: Equatable {
        /// Path inside the archive, folders separated by "/"
        var path: String
        var data: Data

        init(_ path: String, _ data: Data) {
            self.path = path
            self.data = data
        }
    }

    enum ZipError: LocalizedError, Equatable {
        case notAZip
        case damaged(String)
        case unsupported(String)
        case unsafePath(String)

        var errorDescription: String? {
            switch self {
            case .notAZip: return tr("This file is not a ZIP archive", "هذا الملف ليس ملفًا مضغوطًا (ZIP)")
            case .damaged(let what): return tr("The file is damaged: ", "الملف تالف: ") + what
            case .unsupported(let what): return tr("Not supported in this file: ", "غير مدعوم في هذا الملف: ") + what
            case .unsafePath(let path): return tr("The file holds an unsafe path: ", "الملف يحتوي على مسار غير آمن: ") + path
            }
        }
    }

    // MARK: - Writing

    /// Files already compressed (photos, scans, archives) are stored as they are; the others are compressed when that
    /// makes them smaller and the system compressor is there.
    static func make(_ entries: [Entry], date: Date = Date(), compress: Bool = true) throws -> Data {
        guard entries.count < 65_535 else { throw ZipError.unsupported(tr("more than 65,535 files", "أكثر من 65535 ملفًا")) }
        let stamp = dosDateTime(date)
        var out = Data()
        var central = Data()
        for entry in entries {
            let path = try safePath(entry.path)
            let name = Data(path.utf8)
            let crc = CRC32.checksum(entry.data)
            var method: UInt16 = 0
            var body = entry.data
            if compress, entry.data.count > 128, worthCompressing(path), let packed = Deflate.compress(entry.data),
               packed.count < entry.data.count - entry.data.count / 20 {
                method = 8
                body = packed
            }
            guard UInt64(out.count) + UInt64(body.count) < UInt64(UInt32.max) else {
                throw ZipError.unsupported(tr("files over 4 GB", "ملفات أكبر من 4 جيجابايت"))
            }
            let offset = UInt32(out.count)
            let size = UInt32(body.count)
            let fullSize = UInt32(entry.data.count)
            let nameLength = UInt16(name.count)

            var local = Data()
            local.appendLE32(0x0403_4b50)
            local.appendLE16(20)
            local.appendLE16(0x0800)
            local.appendLE16(method)
            local.appendLE16(stamp.time)
            local.appendLE16(stamp.day)
            local.appendLE32(crc)
            local.appendLE32(size)
            local.appendLE32(fullSize)
            local.appendLE16(nameLength)
            local.appendLE16(0)
            local.append(name)
            out.append(local)
            out.append(body)

            var record = Data()
            record.appendLE32(0x0201_4b50)
            record.appendLE16(20)
            record.appendLE16(20)
            record.appendLE16(0x0800)
            record.appendLE16(method)
            record.appendLE16(stamp.time)
            record.appendLE16(stamp.day)
            record.appendLE32(crc)
            record.appendLE32(size)
            record.appendLE32(fullSize)
            record.appendLE16(nameLength)
            record.appendLE16(0)
            record.appendLE16(0)
            record.appendLE16(0)
            record.appendLE16(0)
            record.appendLE32(0)
            record.appendLE32(offset)
            record.append(name)
            central.append(record)
        }
        let centralOffset = UInt32(out.count)
        let count = UInt16(entries.count)
        out.append(central)
        var end = Data()
        end.appendLE32(0x0605_4b50)
        end.appendLE16(0)
        end.appendLE16(0)
        end.appendLE16(count)
        end.appendLE16(count)
        end.appendLE32(UInt32(central.count))
        end.appendLE32(centralOffset)
        end.appendLE16(0)
        out.append(end)
        return out
    }

    static func worthCompressing(_ path: String) -> Bool {
        let packed: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "usdz", "zip", "3eqto", "mp4", "mov", "m4a",
                                   "pdf", "xlsx", "docx", "glb"]
        let last = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = last.lastIndex(of: ".") else { return true }
        let ext = String(last[last.index(after: dot)...]).lowercased()
        return !packed.contains(ext)
    }

    // MARK: - Reading

    /// Every file in the archive; folders, Mac resource folders and hidden files are left out.
    static func read(_ data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        guard bytes.count >= 22 else { throw ZipError.notAZip }
        // The end record is the last 22 bytes, unless the archive carries a comment after it
        var end = -1
        var i = bytes.count - 22
        let lowest = max(0, bytes.count - 22 - 65_535)
        while i >= lowest {
            if bytes.le32(i) == 0x0605_4b50 {
                end = i
                break
            }
            i -= 1
        }
        guard end >= 0 else { throw ZipError.notAZip }
        let count = Int(bytes.le16(end + 10))
        let centralSize = Int(bytes.le32(end + 12))
        // Read as 32 bits without sign: Int has only 32 bits on the web
        let listStart: UInt32 = bytes.le32(end + 16)
        if count == 0xFFFF || listStart == UInt32.max { throw ZipError.unsupported("ZIP64") }
        var p = Int(listStart)
        guard p + centralSize <= end else { throw ZipError.damaged(tr("file list", "قائمة الملفات")) }

        var entries: [Entry] = []
        for _ in 0..<count {
            guard p + 46 <= bytes.count, bytes.le32(p) == 0x0201_4b50 else {
                throw ZipError.damaged(tr("file list", "قائمة الملفات"))
            }
            let flags = bytes.le16(p + 8)
            let method = bytes.le16(p + 10)
            let crc = bytes.le32(p + 16)
            let packedSize = Int(bytes.le32(p + 20))
            let fullSize = Int(bytes.le32(p + 24))
            let nameLength = Int(bytes.le16(p + 28))
            let extraLength = Int(bytes.le16(p + 30))
            let commentLength = Int(bytes.le16(p + 32))
            let localOffset = Int(bytes.le32(p + 42))
            guard p + 46 + nameLength <= bytes.count else { throw ZipError.damaged(tr("file list", "قائمة الملفات")) }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            p += 46 + nameLength + extraLength + commentLength

            if name.hasSuffix("/") || isIgnored(name) { continue }
            guard flags & 1 == 0 else { throw ZipError.unsupported(tr("password-protected files", "ملفات محمية بكلمة سر")) }
            guard localOffset + 30 <= bytes.count, bytes.le32(localOffset) == 0x0403_4b50 else { throw ZipError.damaged(name) }
            let start = localOffset + 30 + Int(bytes.le16(localOffset + 26)) + Int(bytes.le16(localOffset + 28))
            guard start + packedSize <= bytes.count else { throw ZipError.damaged(name) }
            let raw = Data(bytes[start..<(start + packedSize)])
            let body: Data
            switch method {
            case 0: body = raw
            case 8: body = try Inflate.decompress(raw, expectedSize: fullSize)
            default: throw ZipError.unsupported(tr("compression method \(method)", "طريقة الضغط \(method)"))
            }
            guard body.count == fullSize, CRC32.checksum(body) == crc else { throw ZipError.damaged(name) }
            entries.append(Entry(try safePath(name), body))
        }
        return entries
    }

    /// Paths stay inside the folder they are opened into: no absolute paths and no "..".
    static func safePath(_ name: String) throws -> String {
        let parts = name.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
            .filter { !$0.isEmpty && $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { throw ZipError.unsafePath(name) }
        return parts.joined(separator: "/")
    }

    private static func isIgnored(_ name: String) -> Bool {
        let parts = name.split(separator: "/")
        if parts.first == "__MACOSX" { return true }
        guard let last = parts.last else { return true }
        return last.hasPrefix(".")
    }

    static func dosDateTime(_ date: Date) -> (time: UInt16, day: UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year: Int = max(1980, min(2107, c.year ?? 1980))
        let hour: Int = c.hour ?? 0
        let minute: Int = c.minute ?? 0
        let second: Int = c.second ?? 0
        let month: Int = c.month ?? 1
        let dayOfMonth: Int = c.day ?? 1
        let time: Int = (hour << 11) | (minute << 5) | (second / 2)
        let day: Int = ((year - 1980) << 9) | (month << 5) | dayOfMonth
        return (UInt16(time), UInt16(day))
    }
}

// MARK: - Checksum

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        let t = table
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            for byte in buffer {
                let index = Int((c ^ UInt32(byte)) & 0xFF)
                c = t[index] ^ (c >> 8)
            }
        }
        return c ^ 0xFFFF_FFFF
    }
}

// MARK: - Compression

enum Deflate {
    /// Raw deflate (as in ZIP), or nil where the system compressor is not available or the data does not shrink
    static func compress(_ data: Data) -> Data? {
        #if canImport(Compression)
        guard !data.isEmpty else { return nil }
        let capacity = data.count + 1024
        var out = [UInt8](repeating: 0, count: capacity)
        let written: Int = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBufferPointer { dst -> Int in
                guard let s = src.bindMemory(to: UInt8.self).baseAddress, let d = dst.baseAddress else { return 0 }
                return compression_encode_buffer(d, capacity, s, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written > 0 ? Data(out[0..<written]) : nil
        #else
        return nil
        #endif
    }
}

/// Raw deflate decoder (RFC 1951). The system decoder is used where there is one; this one is the fallback and runs
/// everywhere, so the core can be checked on Linux.
enum Inflate {
    static func decompress(_ data: Data, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        #if canImport(Compression)
        if let fast = system(data, expectedSize: expectedSize) { return fast }
        #endif
        var state = InflateState(input: [UInt8](data))
        let out = try state.run()
        return Data(out)
    }

    #if canImport(Compression)
    private static func system(_ data: Data, expectedSize: Int) -> Data? {
        var out = [UInt8](repeating: 0, count: expectedSize)
        let written: Int = data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            out.withUnsafeMutableBufferPointer { dst -> Int in
                guard let s = src.bindMemory(to: UInt8.self).baseAddress, let d = dst.baseAddress else { return 0 }
                return compression_decode_buffer(d, expectedSize, s, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == expectedSize ? Data(out) : nil
    }
    #endif
}

private struct Huffman {
    var count = [Int](repeating: 0, count: 16)
    var symbol: [Int]

    init(lengths: [Int]) {
        symbol = [Int](repeating: 0, count: max(1, lengths.count))
        for length in lengths { count[length] += 1 }
        var offsets = [Int](repeating: 0, count: 16)
        for length in 1..<15 { offsets[length + 1] = offsets[length] + count[length] }
        for (value, length) in lengths.enumerated() where length != 0 {
            symbol[offsets[length]] = value
            offsets[length] += 1
        }
    }
}

private struct InflateState {
    let input: [UInt8]
    var position = 0
    var bitBuffer = 0
    var bitCount = 0
    var out: [UInt8] = []

    init(input: [UInt8]) {
        self.input = input
        out.reserveCapacity(input.count * 3)
    }

    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                               4097, 6145, 8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    static let fixedLengths: Huffman = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144..<256 { lengths[i] = 9 }
        for i in 256..<280 { lengths[i] = 7 }
        return Huffman(lengths: lengths)
    }()
    static let fixedDistances = Huffman(lengths: [Int](repeating: 5, count: 30))

    private func damaged() -> ZipArchive.ZipError { .damaged("deflate") }

    mutating func bits(_ need: Int) throws -> Int {
        var value = bitBuffer
        while bitCount < need {
            guard position < input.count else { throw damaged() }
            value |= Int(input[position]) << bitCount
            position += 1
            bitCount += 8
        }
        bitBuffer = value >> need
        bitCount -= need
        return value & ((1 << need) - 1)
    }

    mutating func run() throws -> [UInt8] {
        var last = 0
        repeat {
            last = try bits(1)
            let type = try bits(2)
            switch type {
            case 0: try stored()
            case 1: try codes(Self.fixedLengths, Self.fixedDistances)
            case 2: try dynamic()
            default: throw damaged()
            }
        } while last == 0
        return out
    }

    mutating func stored() throws {
        bitBuffer = 0
        bitCount = 0
        guard position + 4 <= input.count else { throw damaged() }
        let length = Int(input[position]) | (Int(input[position + 1]) << 8)
        let check = Int(input[position + 2]) | (Int(input[position + 3]) << 8)
        guard length == (~check & 0xFFFF) else { throw damaged() }
        position += 4
        guard position + length <= input.count else { throw damaged() }
        out.append(contentsOf: input[position..<(position + length)])
        position += length
    }

    mutating func decode(_ h: Huffman) throws -> Int {
        var code = 0
        var first = 0
        var index = 0
        for length in 1...15 {
            code |= try bits(1)
            let count = h.count[length]
            if code - count < first { return h.symbol[index + (code - first)] }
            index += count
            first += count
            first <<= 1
            code <<= 1
        }
        throw damaged()
    }

    mutating func codes(_ lengths: Huffman, _ distances: Huffman) throws {
        while true {
            let symbol = try decode(lengths)
            if symbol < 256 {
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let s = symbol - 257
                guard s < 29 else { throw damaged() }
                let extra = try bits(Self.lengthExtra[s])
                let length = Self.lengthBase[s] + extra
                let d = try decode(distances)
                guard d < 30 else { throw damaged() }
                let distanceExtra = try bits(Self.distanceExtra[d])
                let distance = Self.distanceBase[d] + distanceExtra
                guard distance <= out.count else { throw damaged() }
                let start = out.count - distance
                for k in 0..<length { out.append(out[start + k]) }
            }
        }
    }

    mutating func dynamic() throws {
        let literalCount = try bits(5) + 257
        let distanceCount = try bits(5) + 1
        let codeCount = try bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw damaged() }
        var codeLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeCount { codeLengths[Self.order[i]] = try bits(3) }
        let lengthCode = Huffman(lengths: codeLengths)

        let total = literalCount + distanceCount
        var lengths = [Int](repeating: 0, count: total)
        var index = 0
        while index < total {
            let symbol = try decode(lengthCode)
            if symbol < 16 {
                lengths[index] = symbol
                index += 1
                continue
            }
            var value = 0
            var repeatCount = 0
            if symbol == 16 {
                guard index > 0 else { throw damaged() }
                value = lengths[index - 1]
                repeatCount = 3 + (try bits(2))
            } else if symbol == 17 {
                repeatCount = 3 + (try bits(3))
            } else {
                repeatCount = 11 + (try bits(7))
            }
            guard index + repeatCount <= total else { throw damaged() }
            for _ in 0..<repeatCount {
                lengths[index] = value
                index += 1
            }
        }
        guard lengths[256] > 0 else { throw damaged() }
        let literals = Huffman(lengths: Array(lengths[0..<literalCount]))
        let distances = Huffman(lengths: Array(lengths[literalCount..<total]))
        try codes(literals, distances)
    }
}

// MARK: - Little-endian helpers

extension Data {
    mutating func appendLE16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8(v >> 8))
    }

    mutating func appendLE32(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8(v >> 24))
    }
}

private extension Array where Element == UInt8 {
    func le16(_ i: Int) -> UInt16 {
        let a = UInt16(self[i])
        let b = UInt16(self[i + 1]) << 8
        return a | b
    }

    func le32(_ i: Int) -> UInt32 {
        let a = UInt32(self[i])
        let b = UInt32(self[i + 1]) << 8
        let c = UInt32(self[i + 2]) << 16
        let d = UInt32(self[i + 3]) << 24
        return a | b | c | d
    }
}
