import Foundation

/// Trade data: the design as JSON and the element and route lists. The drawings are in the layered PDF and the DXF,
/// the quantities in the workbook. Every file carries the stamp and is named after the project.
enum TradeExport {
    static func elementsFile(_ stamp: ExportStamp) -> String { stamp.fileName("csv", suffix: tr("Elements", "العناصر")) }
    static func routesFile(_ stamp: ExportStamp) -> String { stamp.fileName("csv", suffix: tr("Routes", "المسارات")) }

    /// trades.json and the CSV lists (only those with content)
    @discardableResult
    static func writeData(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp, to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        let json = directory.appendingPathComponent("trades.json")
        try stamp.json(design).write(to: json, options: .atomic)
        urls.append(json)
        urls += try writeLists(plan: plan, design: design, stamp: stamp, to: directory)
        return urls
    }

    @discardableResult
    static func writeLists(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp, to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var urls: [URL] = []
        if !design.items.isEmpty {
            let url = directory.appendingPathComponent(elementsFile(stamp))
            try design.itemCSV(plan: plan, stamp: stamp).write(to: url, atomically: true, encoding: .utf8)
            urls.append(url)
        }
        if !design.routes.isEmpty {
            let url = directory.appendingPathComponent(routesFile(stamp))
            try design.routeCSV(stamp: stamp).write(to: url, atomically: true, encoding: .utf8)
            urls.append(url)
        }
        return urls
    }

    /// The takeoff workbook named exactly after the project: "<project>.xlsx"
    static func workbook(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, stamp: ExportStamp,
                         in directory: URL? = nil) throws -> URL {
        let dir = directory ?? FileManager.default.temporaryDirectory.appendingPathComponent("Takeoff-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(stamp.fileName("xlsx"))
        try TakeoffWorkbook.data(plan: plan, design: design, settings: settings, stamp: stamp).write(to: url, options: .atomic)
        return url
    }
}

/// Quantity workbook: summary, one sheet per trade, rooms and the list of elements.
enum TakeoffWorkbook {
    static func data(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, stamp: ExportStamp) -> Data {
        var sheets = [summary(plan: plan, design: design, stamp: stamp)]
        for trade in Trade.allCases {
            let sections = Takeoff.sections(for: trade, plan: plan, design: design, settings: settings).filter { !$0.rows.isEmpty }
            guard !sections.isEmpty else { continue }
            sheets.append(tradeSheet(trade, sections: sections, stamp: stamp))
        }
        sheets.append(rooms(plan: plan, stamp: stamp))
        if !design.items.isEmpty { sheets.append(elements(plan: plan, design: design, stamp: stamp)) }
        if !design.routes.isEmpty { sheets.append(runs(plan: plan, design: design, settings: settings, stamp: stamp)) }
        // Printed header and footer on every sheet, and a closing stamp row
        let header = "&L&\"-,Bold\"3Eplan&C" + XLSXWriter.headerText(stamp.projectName) + "&R&A"
        let footer = "&L" + XLSXWriter.headerText(stamp.exportLine) + "&R" + tr("Page &P of &N", "صفحة &P من &N")
        sheets = sheets.map { sheet in
            var s = sheet
            s.header = header
            s.footer = footer
            s.rows += [[], [.text(stamp.line)]]
            return s
        }
        let properties = XLSXProperties(title: stamp.projectName, subject: tr("Quantity takeoff", "حصر الكميات"),
                                        keywords: "3Eplan; " + stamp.projectName, created: stamp.exportedAt)
        return XLSXWriter.data(sheets: sheets, rightToLeft: AppLanguage.isArabic, properties: properties)
    }

    private static func summary(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp) -> XLSXSheet {
        let surfaces = Takeoff.surfaces(plan)
        let title = stamp.projectName
        var rows: [[XLSXCell]] = [
            [.text(tr("Quantity takeoff – ", "حصر كميات – ") + title, style: 1)],
            [tr("Item", "البند"), tr("Value", "القيمة"), tr("Unit", "الوحدة")].map { .text($0, style: 2) },
            [.text(tr("Program", "البرنامج")), .text(stamp.appLine), .empty],
            [.text(tr("Project", "المشروع")), .text(title), .empty],
            [.text(tr("Project created", "تاريخ إنشاء المشروع")), .text(stamp.createdText), .empty],
            [.text(tr("Exported", "تاريخ ووقت التصدير")), .text(stamp.exportedText), .empty],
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

    private static func tradeSheet(_ trade: Trade, sections: [QuantitySection], stamp: ExportStamp) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(trade.title + " – " + stamp.projectName, style: 1)],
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

    private static func rooms(plan: FloorPlanData, stamp: ExportStamp) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(tr("Rooms and surfaces", "الغرف والأسطح") + " – " + stamp.projectName, style: 1)],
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

    private static func elements(plan: FloorPlanData, design: TradeDesign, stamp: ExportStamp) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(tr("Elements", "العناصر") + " – " + stamp.projectName, style: 1)],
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

    /// Every run with what it joins, where it lies, its conduit, its wires and their lengths
    private static func runs(plan: FloorPlanData, design: TradeDesign, settings: TradeSettings, stamp: ExportStamp) -> XLSXSheet {
        var rows: [[XLSXCell]] = [
            [.text(tr("Runs", "التمديدات") + " – " + stamp.projectName, style: 1)],
            [tr("Code", "الكود"), tr("Network", "الشبكة"), tr("Purpose", "الغرض"), tr("From", "من"), tr("To", "إلى"), tr("Room", "الغرفة"),
             tr("Laid", "التمديد"), tr("Conduit mm", "القطر مم"), tr("Run m", "طول المسار م"), tr("Wires", "الأسلاك"),
             tr("Wire m each", "طول السلك م"), tr("Bends", "الانحناءات"), tr("Auto", "تلقائي"), tr("Notes", "ملاحظات")].map { .text($0, style: 2) },
        ]
        for r in design.routes.sorted(by: { $0.code < $1.code }) {
            let a = design.item(r.startId), b = design.item(r.endId)
            let room = (a?.roomId ?? b?.roomId).flatMap { plan.room($0)?.name } ?? ""
            rows.append([.text(r.code), .text(r.layer.title), .text(r.kind.title),
                         .text(a.map { "\($0.code) \($0.catalog.title)" } ?? ""), .text(b.map { "\($0.code) \($0.catalog.title)" } ?? ""),
                         .text(room), .text(r.underFloor ? tr("Under the floor", "أرضي") : tr("Ceiling", "سقف")),
                         .number(Double(r.diameterMM)), .number((r.length(in: design) * Double(r.quantity) * 100).rounded() / 100),
                         .text(r.conductors.map(\.title).joined(separator: " / ")),
                         .number(r.conductors.isEmpty ? 0 : (r.conductorLength(in: design, slack: settings.wiring.slack) * 100).rounded() / 100),
                         .number(Double(r.bendCount(in: design))), .text(r.isAuto ? tr("Yes", "نعم") : ""), .text(r.notes)])
        }
        return XLSXSheet(name: tr("Runs", "التمديدات"), rows: rows, columnWidths: [9, 14, 26, 22, 22, 14, 10, 10, 11, 34, 12, 10, 8, 24])
    }
}
