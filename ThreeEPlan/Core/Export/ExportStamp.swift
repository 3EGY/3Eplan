import Foundation

/// What every exported file carries: the app name, the project name exactly as saved, when the project was created
/// and when the file was exported. Also decides file names: the project name as saved, minus characters file systems refuse.
struct ExportStamp: Equatable {
    static let appName = "3Eplan"

    var projectName: String
    var projectCreatedAt: Date
    var exportedAt: Date
    var appVersion: String

    init(projectName: String, projectCreatedAt: Date, exportedAt: Date = Date(), appVersion: String = DeviceInfo.appVersion) {
        self.projectName = projectName
        self.projectCreatedAt = projectCreatedAt
        self.exportedAt = exportedAt
        self.appVersion = appVersion
    }

    init(plan: FloorPlanData, exportedAt: Date = Date()) {
        self.init(projectName: plan.meta.projectName, projectCreatedAt: plan.meta.createdAt, exportedAt: exportedAt)
    }

    // MARK: - Dates

    /// Gregorian calendar, Latin digits, local time: 2026-12-08 14:35
    static func format(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        return f.string(from: date)
    }

    var exportedText: String { Self.format(exportedAt) }
    var createdText: String { Self.format(projectCreatedAt) }

    // MARK: - Lines printed inside the files

    var appLine: String { "\(Self.appName) \(appVersion)" }
    var projectLine: String { tr("Project: ", "المشروع: ") + projectName }
    var createdLine: String { tr("Created: ", "تاريخ الإنشاء: ") + createdText }
    var exportLine: String { tr("Exported from 3Eplan: ", "تم التصدير من 3Eplan: ") + exportedText }
    /// One line for footers and page bottoms
    var line: String { "\(Self.appName) · \(projectName) · " + tr("exported ", "تاريخ التصدير ") + exportedText }

    /// Comment lines for text formats (OBJ, MTL, USDA, Python …), English so every tool reads them
    var commentLines: [String] {
        ["Exported by \(appLine)", "Project: \(projectName)", "Project created: \(createdText)",
         "Exported: \(exportedText) (\(Self.iso(exportedAt)))"]
    }

    /// Embedded as "_exportInfo" in JSON files and as extras in glTF
    var info: [String: String] {
        ["app": Self.appName, "appVersion": appVersion, "project": projectName,
         "projectCreatedAt": Self.iso(projectCreatedAt), "exportedAt": Self.iso(exportedAt), "exportedAtLocal": exportedText]
    }

    /// Stamp row placed at the top of CSV files
    var csvRow: [String] {
        [Self.appName, tr("Project", "المشروع"), projectName, tr("Created", "تاريخ الإنشاء"), createdText,
         tr("Exported", "تاريخ التصدير"), exportedText]
    }

    // MARK: - File names

    /// The project name as saved; only / \ : * ? " < > | and control characters become "-".
    static func fileBase(_ name: String) -> String {
        let refused = Set("/\\:*?\"<>|")
        var out = String(name.map { ch -> Character in
            if refused.contains(ch) || ch.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) { return "-" }
            return ch
        })
        out = out.trimmingCharacters(in: .whitespacesAndNewlines)
        while out.hasPrefix(".") { out.removeFirst() }
        while out.hasSuffix(".") { out.removeLast() }
        out = String(out.prefix(120)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? appName : out
    }

    var fileBase: String { Self.fileBase(projectName) }

    /// "<project>.ext" or "<project> - suffix.ext"
    func fileName(_ ext: String, suffix: String? = nil) -> String {
        (suffix.map { "\(fileBase) - \($0)" } ?? fileBase) + "." + ext
    }

    // MARK: - JSON

    /// Encodes a value as the usual pretty JSON with an "_exportInfo" object first. Readers ignore the extra key.
    func json<T: Encodable>(_ value: T) throws -> Data {
        let body = try JSONCoding.encoder.encode(value)
        let text = String(decoding: body, as: UTF8.self)
        guard text.hasPrefix("{") else { return body }
        let infoText = String(decoding: try JSONCoding.encoder.encode(info), as: UTF8.self)
            .replacingOccurrences(of: "\n", with: "\n  ")
        let rest = text.dropFirst()
        if rest.trimmingCharacters(in: .whitespacesAndNewlines) == "}" {
            return Data("{\n  \"_exportInfo\" : \(infoText)\n}".utf8)
        }
        return Data(("{\n  \"_exportInfo\" : \(infoText)," + rest).utf8)
    }
}
