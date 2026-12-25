import Foundation

@MainActor
final class ExportedStorage: ObservableObject {
    @Published private(set) var items: [ExportedIPAItem] = []

    nonisolated static var exportDirectoryURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("ExportedIPAs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    nonisolated static func makeUniqueDestinationURL(baseName: String) throws -> URL {
        let dir = exportDirectoryURL
        let fileManager = FileManager.default
        let cleanBase = ZipInspectionResult.sanitizeFileName(baseName)

        var candidate = dir.appendingPathComponent("\(cleanBase).ipa")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(cleanBase)-\(counter).ipa")
            counter += 1
        }
        return candidate
    }

    nonisolated static func buildItem(for fileURL: URL) throws -> ExportedIPAItem {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let created = (attrs[.modificationDate] as? Date)
            ?? (attrs[.creationDate] as? Date)
            ?? Date()

        return ExportedIPAItem(
            id: fileURL.lastPathComponent,
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            fileSize: size,
            createdAt: created
        )
    }

    init() {
        reload()
    }

    func reload() {
        let dir = Self.exportDirectoryURL
        let fileManager = FileManager.default

        guard let urls = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            items = []
            return
        }

        let loaded: [ExportedIPAItem] = urls
            .filter { $0.pathExtension.lowercased() == "ipa" }
            .compactMap { try? Self.buildItem(for: $0) }
            .sorted { $0.createdAt > $1.createdAt }

        items = loaded
    }

    func delete(_ item: ExportedIPAItem) {
        try? FileManager.default.removeItem(at: item.fileURL)
        reload()
    }

    func deleteAll() {
        for item in items {
            try? FileManager.default.removeItem(at: item.fileURL)
        }
        reload()
    }

    func rename(_ item: ExportedIPAItem, newBaseName: String) throws {
        let clean = ZipInspectionResult.sanitizeFileName(newBaseName)
        let newURL = Self.exportDirectoryURL.appendingPathComponent("\(clean).ipa")
        if newURL == item.fileURL { return }
        if FileManager.default.fileExists(atPath: newURL.path) {
            throw Zip2IPAError.exportFailed("Đã có tệp cùng tên \(clean).ipa.")
        }
        try FileManager.default.moveItem(at: item.fileURL, to: newURL)
        reload()
    }

    var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.fileSize }
    }

    var formattedTotalSize: String {
        ByteCountFormatter.string(fromByteCount: totalSizeBytes, countStyle: .file)
    }
}
