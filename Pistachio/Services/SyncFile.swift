import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist so AirDrop, Files, Mail and messaging apps can open it with this app.
    static let householdSync = UTType(exportedAs: "com.hitesh.pistachio.sync", conformingTo: .json)
}

/// Sync by file: the sender shares a `.hhsync` file any way they like (AirDrop, WhatsApp,
/// email, Files) and the receiver opens it. The receiver sees the same preview as nearby sync.
enum SyncFile {
    static func write(_ bundle: SyncBundle) throws -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        let safeName = bundle.senderName.filter { $0.isLetter || $0.isNumber }
        let name = "\(bundle.householdID)-\(safeName.isEmpty ? "member" : safeName)-\(f.string(from: bundle.sentAt)).\(SyncBundle.fileExtension)"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("outgoing", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try bundle.encoded().write(to: url, options: .atomic)
        return url
    }

    static func read(_ url: URL) throws -> SyncBundle {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try SyncBundle.decode(try Data(contentsOf: url))
    }

    static func writeText(_ text: String, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
