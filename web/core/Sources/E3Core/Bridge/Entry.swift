import FoundationEssentials
import WASILibc

// The page calls one function, `e3_call(name, payload)`, and reads the answer from `e3_result`.
// Payloads and answers are JSON, or raw bytes for files (GLB, DXF, XLSX, 3EQTO).

/// What a call gives back
enum Answer {
    case json(Data)
    case bytes(Data)
}

/// An error shown to the user as it is
struct Refusal: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

enum Bridge {
    typealias Handler = (Data) throws -> Answer

    nonisolated(unsafe) static var handlers: [String: Handler] = {
        var table: [String: Handler] = [:]
        registerSystem(&table)
        registerPlan(&table)
        registerTrades(&table)
        registerFiles(&table)
        registerDrawings(&table)
        registerLighting(&table)
        registerViewer(&table)
        return table
    }()

    nonisolated(unsafe) static var result: UnsafeMutableRawPointer?
    nonisolated(unsafe) static var resultLength = 0

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.withoutEscapingSlashes]
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        return e
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        try JSONCoding.decoder.decode(type, from: data.isEmpty ? Data("{}".utf8) : data)
    }

    static func json<T: Encodable>(_ value: T) throws -> Answer { .json(try encoder.encode(value)) }

    /// 0: JSON, 1: bytes, 2: an error as text
    static func call(_ name: String, _ payload: Data) -> Int32 {
        // "files.add:photos/a.jpg" → handler "files.add" with the rest as its argument
        let cut = name.firstIndex(of: ":")
        let key = cut.map { String(name[..<$0]) } ?? name
        argument = cut.map { String(name[name.index(after: $0)...]) } ?? ""
        guard let handler = handlers[key] else {
            store(Data("Unknown call: \(name)".utf8))
            return 2
        }
        do {
            switch try handler(payload) {
            case .json(let data): store(data); return 0
            case .bytes(let data): store(data); return 1
            }
        } catch {
            store(Data(text(of: error).utf8))
            return 2
        }
    }

    /// What follows ":" in the call's name
    nonisolated(unsafe) static var argument = ""

    static func text(of error: Error) -> String {
        if let e = error as? Refusal { return e.text }
        if let e = error as? PlacementError { return e.message }
        if let e = error as? WallEditError { return e.message }
        if let e = error as? LocalizedError, let t = e.errorDescription { return t }
        return String(String(describing: error).prefix(400))
    }

    private static func store(_ data: Data) {
        if let old = result { old.deallocate() }
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(1, data.count), alignment: 8)
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress { p.copyMemory(from: base, byteCount: data.count) }
        }
        result = p
        resultLength = data.count
    }
}

@_cdecl("e3_alloc")
public func e3Alloc(_ count: Int32) -> UnsafeMutableRawPointer {
    UnsafeMutableRawPointer.allocate(byteCount: max(1, Int(count)), alignment: 8)
}

@_cdecl("e3_free")
public func e3Free(_ p: UnsafeMutableRawPointer) { p.deallocate() }

@_cdecl("e3_call")
public func e3Call(_ name: UnsafeMutableRawPointer, _ nameLength: Int32, _ payload: UnsafeMutableRawPointer, _ payloadLength: Int32) -> Int32 {
    let key = String(decoding: UnsafeRawBufferPointer(start: name, count: Int(nameLength)), as: UTF8.self)
    let data = payloadLength > 0 ? Data(bytes: payload, count: Int(payloadLength)) : Data()
    return Bridge.call(key, data)
}

@_cdecl("e3_result")
public func e3Result() -> UnsafeMutableRawPointer? { Bridge.result }

@_cdecl("e3_result_length")
public func e3ResultLength() -> Int32 { Int32(Bridge.resultLength) }
