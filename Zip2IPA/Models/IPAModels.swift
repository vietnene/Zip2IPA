import Foundation
import UIKit
import ZIPFoundation

enum ZipStructureKind: String, Sendable {
    case standardPayload = "Chuẩn Payload/*.app"
    case nestedPayload = "Payload/*.app bị bọc thư mục"
    case directAppBundle = "Thư mục *.app trực tiếp"
    case wrappedIPA = "Chứa file .ipa bên trong ZIP"
    case invalid = "Không hợp lệ"

    var badgeColorName: String {
        switch self {
        case .standardPayload, .wrappedIPA:
            return "green"
        case .nestedPayload, .directAppBundle:
            return "orange"
        case .invalid:
            return "red"
        }
    }

    var shortDescription: String {
        switch self {
        case .standardPayload:
            return "Cấu trúc chuẩn Payload/*.app sẵn sàng đóng gói sang .ipa."
        case .nestedPayload:
            return "Thư mục Payload/*.app nằm trong thư mục phụ — app sẽ tự đưa về gốc chuẩn."
        case .directAppBundle:
            return "Chỉ có thư mục *.app — app sẽ tự bọc vào Payload/*.app chuẩn iOS."
        case .wrappedIPA:
            return "Phát hiện file .ipa lồng bên trong ZIP (ví dụ bản tải từ GitHub Actions)."
        case .invalid:
            return "Không tìm thấy gói .app hoặc file .ipa hợp lệ bên trong tệp này."
        }
    }
}

struct ZipInspectionResult: Sendable {
    let sourceURL: URL
    let sourceFileName: String
    let sourceFileSize: Int64
    let structureKind: ZipStructureKind

    // Thông tin gói .app (nếu đọc trực tiếp được từ Info.plist)
    let appFolderName: String?
    let appEntryPrefix: String?
    let wrappedIPAEntryPath: String?
    let wrappedIPAUncompressedSize: Int64?

    let displayName: String
    let bundleIdentifier: String
    let shortVersion: String
    let buildVersion: String
    let minimumOSVersion: String
    let executableName: String

    let hasCodeSignature: Bool
    let plugInsCount: Int
    let hasWatchApp: Bool

    let iconPNGData: Data?

    var isValid: Bool {
        structureKind != .invalid
    }

    var hasAppleSystemBundleID: Bool {
        bundleIdentifier.lowercased().hasPrefix("com.apple.")
    }

    var suggestedSafeBundleID: String {
        let lower = bundleIdentifier.lowercased()
        if lower.hasPrefix("com.apple.") {
            let tail = String(bundleIdentifier.dropFirst("com.apple.".count))
            let cleanedTail = tail.isEmpty ? "app" : tail
            return "com.zip2ipa.\(cleanedTail)"
        }
        return bundleIdentifier.isEmpty ? "com.zip2ipa.app" : "\(bundleIdentifier).signed"
    }

    var canUseFastConvertWithoutEdits: Bool {
        structureKind == .standardPayload || structureKind == .wrappedIPA
    }

    /// Giữ nguyên tên tệp .zip gốc (ví dụ SONIC_NoKey_v3.zip -> SONIC_NoKey_v3)
    var originalFileBaseName: String {
        let rawName = sourceFileName
        let stem = URL(fileURLWithPath: rawName).deletingPathExtension().lastPathComponent
        return Self.sanitizeFileName(stem.isEmpty ? "ConvertedApp" : stem)
    }

    /// Gợi ý theo tên ứng dụng & phiên bản đọc từ Info.plist
    var appMetadataBaseName: String {
        if let wrappedPath = wrappedIPAEntryPath {
            let base = URL(fileURLWithPath: wrappedPath).deletingPathExtension().lastPathComponent
            if !base.isEmpty {
                return Self.sanitizeFileName(base)
            }
        }
        if !displayName.isEmpty && displayName != "Không rõ" && displayName != "Không nhận diện được" {
            let verPart = shortVersion.isEmpty ? "" : "_\(shortVersion)"
            return Self.sanitizeFileName("\(displayName)\(verPart)")
        }
        return originalFileBaseName
    }

    var suggestedOutputBaseName: String {
        originalFileBaseName
    }

    static func sanitizeFileName(_ raw: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let parts = raw.components(separatedBy: invalid).filter { !$0.isEmpty }
        let joined = parts.joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? "ConvertedApp" : joined
    }
}

enum IPACompressionMode: String, CaseIterable, Identifiable, Sendable {
    case deflate = "Tiêu chuẩn (Nhỏ gọn)"
    case store = "Nhanh (Ít nóng máy)"

    var id: String { rawValue }

    var zipMethod: CompressionMethod {
        switch self {
        case .deflate:
            return .deflate
        case .store:
            return .none
        }
    }

    var detailText: String {
        switch self {
        case .deflate:
            return "Nén chuẩn ZIP Deflate, file .ipa nhẹ hơn khi chia sẻ."
        case .store:
            return "Đóng gói không nén lại, tốc độ rất nhanh cho game/app nặng."
        }
    }
}

struct IPAConversionOptions: Sendable {
    var outputFileName: String = ""
    var removeCodeSignature: Bool = true
    var removePlugInsAndWatch: Bool = false
    var enableFileSharing: Bool = false

    var modifyMetadata: Bool = false
    var customDisplayName: String = ""
    var customBundleIdentifier: String = ""
    var customShortVersion: String = ""

    var compressionMode: IPACompressionMode = .deflate

    func needsRepackaging(for inspection: ZipInspectionResult) -> Bool {
        if inspection.structureKind == .nestedPayload || inspection.structureKind == .directAppBundle {
            return true
        }
        if modifyMetadata || enableFileSharing || removePlugInsAndWatch {
            return true
        }
        if removeCodeSignature {
            // Với wrappedIPA chưa kiểm tra sâu bên trong -> luôn giải nén để đảm bảo sạch chữ ký cũ
            if inspection.structureKind == .wrappedIPA {
                return true
            }
            if inspection.hasCodeSignature {
                return true
            }
        }
        return false
    }
}

struct ExportedIPAItem: Identifiable, Hashable, Sendable {
    let id: String
    let fileURL: URL
    let fileName: String
    let fileSize: Int64
    let createdAt: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

struct ConversionSummary: Sendable {
    let exportedItem: ExportedIPAItem
    let usedFastPath: Bool
    let removedSignatureItems: Int
    let removedExtensionsCount: Int
    let updatedMetadata: Bool
    let restoredExecutablePermission: Bool
    let durationSeconds: Double
}

enum Zip2IPAError: LocalizedError {
    case unreadableSource(String)
    case invalidZipArchive(String)
    case appBundleNotFound
    case plistReadFailed
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableSource(let detail):
            return "Không thể truy cập tệp đã chọn: \(detail)"
        case .invalidZipArchive(let detail):
            return "Tệp ZIP không hợp lệ hoặc bị hỏng: \(detail)"
        case .appBundleNotFound:
            return "Không tìm thấy thư mục *.app (chứa Info.plist) hợp lệ bên trong tệp nén."
        case .plistReadFailed:
            return "Không thể đọc hoặc cập nhật tệp Info.plist của ứng dụng."
        case .exportFailed(let detail):
            return "Xuất tệp .ipa thất bại: \(detail)"
        }
    }
}
