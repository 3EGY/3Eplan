import Foundation

/// Minimal .xlsx writer (no dependencies), ported from 3EQTO: shared styles, numbers kept as numbers,
/// right-to-left sheets for Arabic, frozen header rows and column widths.
struct XLSXCell {
    enum Value {
        case text(String)
        case number(Double)
        case empty
    }
    var value: Value
    /// 0 normal · 1 title · 2 header · 3 section · 4 number · 5 bold number
    var style: Int = 0

    static func text(_ s: String, style: Int = 0) -> XLSXCell { XLSXCell(value: .text(s), style: style) }
    static func number(_ d: Double, style: Int = 4) -> XLSXCell { XLSXCell(value: .number(d), style: style) }
    static func number(_ d: Double?, style: Int = 4) -> XLSXCell { d.map { XLSXCell(value: .number($0), style: style) } ?? .empty }
    static var empty: XLSXCell { XLSXCell(value: .empty) }
}

struct XLSXSheet {
    var name: String
    var rows: [[XLSXCell]]
    var columnWidths: [Double]
    /// Rows frozen at the top (title + header)
    var frozenRows = 2
}

enum XLSXWriter {
    static func data(sheets: [XLSXSheet], rightToLeft: Bool) -> Data {
        var archive = StoredZIPArchive()
        archive.add(name: "[Content_Types].xml", text: contentTypes(sheets.count))
        archive.add(name: "_rels/.rels", text: rootRels)
        archive.add(name: "xl/workbook.xml", text: workbook(sheets))
        archive.add(name: "xl/_rels/workbook.xml.rels", text: workbookRels(sheets.count))
        archive.add(name: "xl/styles.xml", text: styles)
        for (i, sheet) in sheets.enumerated() {
            archive.add(name: "xl/worksheets/sheet\(i + 1).xml", text: worksheet(sheet, rightToLeft: rightToLeft))
        }
        return archive.data()
    }

    // MARK: - Parts

    private static func contentTypes(_ count: Int) -> String {
        let sheets = (1...max(count, 1)).map {
            "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        \(sheets)</Types>
        """
    }

    private static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    </Relationships>
    """

    private static func workbook(_ sheets: [XLSXSheet]) -> String {
        var used = Set<String>()
        let list = sheets.enumerated().map { i, s -> String in
            var name = sheetName(s.name)
            if used.contains(name) { name = String(name.prefix(27)) + " \(i + 1)" }
            used.insert(name)
            return "<sheet name=\"\(escape(name))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>\(list)</sheets></workbook>
        """
    }

    private static func workbookRels(_ count: Int) -> String {
        let sheets = (0..<count).map {
            "<Relationship Id=\"rId\($0 + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>"
        }.joined()
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        \(sheets)<Relationship Id="rId\(count + 1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        </Relationships>
        """
    }

    /// 0 normal · 1 title · 2 header · 3 section · 4 number 0.00 · 5 bold number
    private static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
    <numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0.00"/></numFmts>\
    <fonts count="3"><font><sz val="11"/><name val="Calibri"/></font>\
    <font><b/><sz val="14"/><color rgb="FF1F3864"/><name val="Calibri"/></font>\
    <font><b/><sz val="11"/><name val="Calibri"/></font></fonts>\
    <fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>\
    <fill><patternFill patternType="solid"><fgColor rgb="FFDCE6F1"/><bgColor indexed="64"/></patternFill></fill>\
    <fill><patternFill patternType="solid"><fgColor rgb="FFF2F2F2"/><bgColor indexed="64"/></patternFill></fill></fills>\
    <borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>\
    <border><left style="thin"><color rgb="FFBFBFBF"/></left><right style="thin"><color rgb="FFBFBFBF"/></right>\
    <top style="thin"><color rgb="FFBFBFBF"/></top><bottom style="thin"><color rgb="FFBFBFBF"/></bottom><diagonal/></border></borders>\
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
    <cellXfs count="6">\
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyBorder="1"><alignment vertical="center" wrapText="1"/></xf>\
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>\
    <xf numFmtId="0" fontId="2" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>\
    <xf numFmtId="0" fontId="2" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>\
    <xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyBorder="1"/>\
    <xf numFmtId="164" fontId="2" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>\
    </cellXfs></styleSheet>
    """

    private static func worksheet(_ sheet: XLSXSheet, rightToLeft: Bool) -> String {
        let cols = sheet.columnWidths.enumerated().map { i, w in
            "<col min=\"\(i + 1)\" max=\"\(i + 1)\" width=\"\(Units.meters(w, digits: 1))\" customWidth=\"1\"/>"
        }.joined()
        let pane = sheet.frozenRows > 0
            ? "<pane ySplit=\"\(sheet.frozenRows)\" topLeftCell=\"A\(sheet.frozenRows + 1)\" activePane=\"bottomLeft\" state=\"frozen\"/>" : ""
        var rows = ""
        for (r, row) in sheet.rows.enumerated() {
            var cells = ""
            for (c, cell) in row.enumerated() {
                let ref = column(c) + String(r + 1)
                switch cell.value {
                case .text(let s):
                    cells += "<c r=\"\(ref)\" s=\"\(cell.style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(s))</t></is></c>"
                case .number(let d):
                    let v = d.isFinite ? String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), d) : "0"
                    cells += "<c r=\"\(ref)\" s=\"\(cell.style)\"><v>\(v)</v></c>"
                case .empty:
                    cells += "<c r=\"\(ref)\" s=\"\(cell.style)\"/>"
                }
            }
            rows += "<row r=\"\(r + 1)\">\(cells)</row>"
        }
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <sheetViews><sheetView workbookViewId="0"\(rightToLeft ? " rightToLeft=\"1\"" : "")>\(pane)</sheetView></sheetViews>\
        \(cols.isEmpty ? "" : "<cols>\(cols)</cols>")<sheetData>\(rows)</sheetData></worksheet>
        """
    }

    static func column(_ index: Int) -> String {
        var n = index + 1, s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(UInt8(65 + r))) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// Excel sheet names: max 31 characters, without : \ / ? * [ ]
    static func sheetName(_ s: String) -> String {
        let cleaned = s.filter { !":\\/?*[]".contains($0) }
        return String((cleaned.isEmpty ? "Sheet" : cleaned).prefix(31))
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                // Drop control characters that are invalid in XML 1.0
                if ch.value < 0x20 && ch != "\n" && ch != "\t" && ch != "\r" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}

/// ZIP archive with stored (uncompressed) entries — what .xlsx needs. Ported from 3EQTO.
struct StoredZIPArchive {
    private struct Entry {
        let name: String
        let size: UInt32
        let crc32: UInt32
        let localOffset: UInt32
    }

    private var content = Data()
    private var entries: [Entry] = []

    mutating func add(name: String, text: String) { add(name: name, data: Data(text.utf8)) }

    mutating func add(name: String, data: Data) {
        let nameData = Data(name.utf8)
        let offset = UInt32(content.count)
        let crc = CRC32.checksum(data)
        content.appendLE32(0x04034B50)
        content.appendLE16(20)
        content.appendLE16(0x0800)
        content.appendLE16(0)
        content.appendLE16(0)
        content.appendLE16(0)
        content.appendLE32(crc)
        content.appendLE32(UInt32(data.count))
        content.appendLE32(UInt32(data.count))
        content.appendLE16(UInt16(nameData.count))
        content.appendLE16(0)
        content.append(nameData)
        content.append(data)
        entries.append(Entry(name: name, size: UInt32(data.count), crc32: crc, localOffset: offset))
    }

    mutating func data() -> Data {
        var out = content
        let centralOffset = UInt32(out.count)
        for e in entries {
            let nameData = Data(e.name.utf8)
            out.appendLE32(0x02014B50)
            out.appendLE16(20)
            out.appendLE16(20)
            out.appendLE16(0x0800)
            out.appendLE16(0)
            out.appendLE16(0)
            out.appendLE16(0)
            out.appendLE32(e.crc32)
            out.appendLE32(e.size)
            out.appendLE32(e.size)
            out.appendLE16(UInt16(nameData.count))
            out.appendLE16(0)
            out.appendLE16(0)
            out.appendLE16(0)
            out.appendLE16(0)
            out.appendLE32(0)
            out.appendLE32(e.localOffset)
            out.append(nameData)
        }
        let centralSize = UInt32(out.count) - centralOffset
        out.appendLE32(0x06054B50)
        out.appendLE16(0)
        out.appendLE16(0)
        out.appendLE16(UInt16(entries.count))
        out.appendLE16(UInt16(entries.count))
        out.appendLE32(centralSize)
        out.appendLE32(centralOffset)
        out.appendLE16(0)
        return out
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = (crc & 1) == 1 ? 0xEDB88320 ^ (crc >> 1) : crc >> 1 }
        return crc
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func appendLE16(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func appendLE32(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }
}
