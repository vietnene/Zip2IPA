import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static var ipaArchive: UTType {
        UTType(filenameExtension: "ipa") ?? UTType(importedAs: "com.apple.itunes.ipa")
    }
}

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [fileURL],
            applicationActivities: nil
        )
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct IPAExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.ipaArchive, .data] }
    static var writableContentTypes: [UTType] { [.ipaArchive] }

    let sourceURL: URL

    init(sourceURL: URL) {
        self.sourceURL = sourceURL
    }

    init(configuration: ReadConfiguration) throws {
        throw Zip2IPAError.exportFailed("Chế độ chỉ hỗ trợ xuất tệp .ipa.")
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: sourceURL, options: [])
    }
}
