import Foundation

/// Files for the trades: the design as JSON, element and route lists, the quantity workbook and the trade drawings.
enum TradeExport {
    static let files = ["trades.json", "elements.csv", "routes.csv", "takeoff.xlsx", "trades_plan.pdf"]

    @discardableResult
    static func write(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let urls = files.map { directory.appendingPathComponent($0) }
        try JSONCoding.encoder.encode(design).write(to: urls[0], options: .atomic)
        try design.itemCSV(plan: plan).write(to: urls[1], atomically: true, encoding: .utf8)
        try design.routeCSV().write(to: urls[2], atomically: true, encoding: .utf8)
        try TakeoffWorkbook.data(plan: plan, design: design, settings: settings, title: plan.meta.projectName).write(to: urls[3], options: .atomic)
        try TradeDrawing.pdf(plan: plan, design: design).write(to: urls[4], options: .atomic)
        return urls
    }

    /// Only the workbook, for the share button of the takeoff screen.
    static func workbook(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, title: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Takeoff-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\?%*|\"<>:")).joined(separator: "-")
        let url = dir.appendingPathComponent((safe.isEmpty ? "takeoff" : safe) + " - " + tr("Takeoff", "حصر") + ".xlsx")
        try TakeoffWorkbook.data(plan: plan, design: design, settings: settings, title: title).write(to: url, options: .atomic)
        return url
    }
}

/// Quantity workbook: summary, one sheet per trade, rooms and the list of elements.
enum TakeoffWorkbook {
    static func data(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, title: String) -> Data {
        var sheets = [summary(plan: plan, design: design, title: title)]
        for trade in Trade.allCases {
            let sections = Takeoff.sections(for: trade, plan: plan, design: design, settings: settings).filter { !$0.rows.isEmpty }
            guard !sections.isEmpty else { continue }
            sheets.append(tradeSheet(trade, sections: sections))
        }
        sheets.append(rooms(plan: plan))
        if !design.items.isEmpty { sheets.append(elements(plan: plan, design: design)) }
        return XLSXWriter.data(sheets: sheets, rightToLeft: AppLanguage.isArabic)
    }

    private static func summary(plan: FloorPlanData, design: TradeDesign, title: String) -> XLSXSheet {
        let surfaces = Takeoff.surfaces(plan)
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        var rows: [[XLSXCell]] = [
            [.text(tr("Quantity takeoff – ", "حصر كميات – ") + title, style: 1)],
            [tr("Item", "البند"), tr("Value", "القيمة"), tr("Unit", "الوحدة")].map { .text($0, style: 2) },
            [.text(tr("Project", "المشروع")), .text(title), .empty],
            [.text(tr("Exported", "تاريخ التصدير")), .text(df.string(from: Date())), .empty],
            [.text(tr("Rooms", "عدد الغرف")), .number(Double(plan.rooms.count)), .text(QuantityUnit.each)],
            [.text(tr("Floor area", "مساحة الأرضيات")), .number(surfaces.reduce(0) { $0 + $1.floorArea }), .text(QuantityUnit.squareMeter)],
            [.text(tr("Walls (net)", "الحوائط (صافي)")), .number(surfaces.reduce(0) { $0 + $1.wallNet }), .text(QuantityUnit.squareMeter)],
            [.text(tr("Openings", "الفتحات")), .number(Double(plan.openings.count)), .text(QuantityUnit.each)],
        ]
        rows.append([.text(tr("Elements by trade", "العناصر حسب التخصص"), style: 3), .text("", style: 3), .text("", style: 3)])
        for trade in Trade.allCases where trade.placesItems {
            let items = design.items(for: trade)
            guard !items.isEmpty else { continue }
            let existing = items.filter { $0.status == .existing }.count
            rows.append([.text(trade.title + " – " + tr("existing", "قائم")), .number(Double(existing)), .text(QuantityUnit.each)])
            rows.append([.text(trade.title + " – " + tr("proposed", "مقترح")), .number(Double(items.count - existing)), .text(QuantityUnit.each)])
            let pipes = design.pipeMeters(trade: trade)
            if pipes > 0 {
                rows.append([.text(trade.title + " – " + tr("routes", "مسارات")), .number(pipes), .text(QuantityUnit.meter)])
            }
        }
        return XLSXSheet(name: tr("Summary", "ملخص"), rows: rows, columnWidths: [34, 26, 12])
    }

    private static func tradeSheet(_ trade: Trade, sections: [QuantitySection]) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(trade.title, style: 1)],
            [tr("Item", "البند"), tr("Details", "التفاصيل"), tr("Unit", "الوحدة"), tr("Existing", "قائم"),
             tr("Proposed", "مقترح"), tr("Total", "الإجمالي")].map { .text($0, style: 2) },
        ]
        for section in sections {
            rows.append([XLSXCell.text(section.title, style: 3)] + Array(repeating: XLSXCell.text("", style: 3), count: 5))
            for row in section.rows {
                rows.append([.text(row.title), .text(row.detail ?? ""), .text(row.unit),
                             .number(row.existing), .number(row.proposed), .number(row.quantity, style: 5)])
            }
        }
        return XLSXSheet(name: trade.title, rows: rows, columnWidths: [32, 30, 10, 11, 11, 13])
    }

    private static func rooms(plan: FloorPlanData) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(tr("Rooms and surfaces", "الغرف والأسطح"), style: 1)],
            [tr("Room", "الغرفة"), tr("Floor m²", "الأرضية م²"), tr("Perimeter m", "المحيط م"), tr("Height m", "الارتفاع م"),
             tr("Walls gross m²", "الحوائط إجمالي م²"), tr("Openings m²", "الفتحات م²"), tr("Walls net m²", "الحوائط صافي م²"),
             tr("Ceiling m²", "السقف م²")].map { .text($0, style: 2) },
        ]
        for s in Takeoff.surfaces(plan) {
            rows.append([.text(s.name), .number(s.floorArea), .number(s.perimeter), .number(s.height), .number(s.wallGross),
                         .number(s.openingArea), .number(s.wallNet), .number(s.ceilingArea)])
        }
        return XLSXSheet(name: tr("Rooms", "الغرف"), rows: rows, columnWidths: [22, 12, 12, 12, 16, 14, 16, 12])
    }

    private static func elements(plan: FloorPlanData, design: TradeDesign) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(tr("Elements", "العناصر"), style: 1)],
            [tr("Code", "الكود"), tr("Trade", "التخصص"), tr("Type", "النوع"), tr("Status", "الحالة"), tr("Room", "الغرفة"),
             tr("Wall", "الحائط"), tr("Height cm", "الارتفاع سم"), "X m", "Y m", tr("Notes", "ملاحظات")].map { .text($0, style: 2) },
        ]
        for item in design.items.sorted(by: { $0.code < $1.code }) {
            rows.append([.text(item.code), .text(item.trade.title), .text(item.catalog.title), .text(item.status.title),
                         .text(item.roomId.flatMap { plan.room($0)?.name } ?? ""), .text(item.wallId ?? ""),
                         .number((item.position.z * 100).rounded()), .number(item.position.x), .number(item.position.y), .text(item.notes)])
        }
        return XLSXSheet(name: tr("Elements", "العناصر"), rows: rows, columnWidths: [10, 16, 26, 10, 16, 8, 12, 9, 9, 30])
    }
}
