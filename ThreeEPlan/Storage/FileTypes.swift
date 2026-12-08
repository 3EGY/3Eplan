import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// "<project>.3EQTO": the whole project in one file (declared in Info.plist; the app owns it)
    static let threeEQTO = UTType(exportedAs: ProjectPackage.typeIdentifier, conformingTo: .data)
}

enum ExternalFile {
    /// Reads a file chosen in Files or sent from another app (it may sit outside the app, or still be downloading
    /// from iCloud). A copy the system left in Documents/Inbox is removed afterwards.
    static func read(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access { url.stopAccessingSecurityScopedResource() }
            removeInboxCopy(url)
        }
        var coordinatorError: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readable in
            result = Result { try Data(contentsOf: readable) }
        }
        if let coordinatorError { throw coordinatorError }
        return try result.get()
    }

    private static func removeInboxCopy(_ url: URL) {
        let inbox = AppFolders.documents.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().path
        let path = url.resolvingSymlinksInPath().path
        if path.hasPrefix(inbox + "/") { try? FileManager.default.removeItem(at: url) }
    }
}
