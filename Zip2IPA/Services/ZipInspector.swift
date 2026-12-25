import Foundation
import UIKit
import ZIPFoundation

enum ZipInspector {
    static func inspect(url: URL, originalDisplayFileName: String? = nil) throws -> ZipInspectionResult {
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        let fileManager = FileManager.default

        let attrs = try fileManager.attributesOfItem(atPath: resolvedURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let fileName = (originalDisplayFileName?.isEmpty == false)
            ? originalDisplayFileName!
            : resolvedURL.lastPathComponent

        let archive: Archive
        do {
            archive = try Archive(url: resolvedURL, accessMode: .read)
        } catch {
            throw Zip2IPAError.invalidZipArchive(error.localizedDescription)
        }

        var entries: [Entry] = []
        for entry in archive {
            let normalized = normalizePath(entry.path)
            if shouldIgnoreEntry(normalized) {
                continue
            }
            entries.append(entry)
        }

        // 1. Tìm tất cả ứng viên Info.plist nằm ngay trong một thư mục *.app
        struct AppCandidate {
            let infoEntry: Entry
            let components: [String]
            let appIndex: Int
            let appFolderName: String
            let appPrefix: String
        }

        var candidates: [AppCandidate] = []
        for entry in entries where entry.type == .file {
            let norm = normalizePath(entry.path)
            let comps = norm.split(separator: "/").map(String.init)
            guard comps.count >= 2,
                  comps.last == "Info.plist",
                  comps[comps.count - 2].lowercased().hasSuffix(".app") else {
                continue
            }

            // Bỏ qua các .app nằm lồng bên trong PlugIns/ hoặc Watch/ hoặc Frameworks/ của một .app khác
            let parentComps = comps.dropLast(2)
            let isNestedInsideAnotherApp = parentComps.contains { comp in
                let lower = comp.lowercased()
                return lower.hasSuffix(".app") || lower.hasSuffix(".appex") || lower.hasSuffix(".framework")
            }
            if isNestedInsideAnotherApp {
                continue
            }

            let appIdx = comps.count - 2
            let appFolder = comps[appIdx]
            let prefix = comps[0...appIdx].joined(separator: "/") + "/"
            candidates.append(
                AppCandidate(
                    infoEntry: entry,
                    components: comps,
                    appIndex: appIdx,
                    appFolderName: appFolder,
                    appPrefix: prefix
                )
            )
        }

        // Ưu tiên Payload/*.app ngay gốc, sau đó đến độ sâu nông nhất
        candidates.sort { lhs, rhs in
            let lhsStandard = (lhs.components.count == 3 && lhs.components[0] == "Payload")
            let rhsStandard = (rhs.components.count == 3 && rhs.components[0] == "Payload")
            if lhsStandard != rhsStandard {
                return lhsStandard
            }
            return lhs.components.count < rhs.components.count
        }

        if let chosen = candidates.first {
            let structureKind: ZipStructureKind
            if chosen.components.count == 3 && chosen.components[0] == "Payload" {
                structureKind = .standardPayload
            } else if chosen.appIndex >= 1 && chosen.components[chosen.appIndex - 1] == "Payload" {
                structureKind = .nestedPayload
            } else {
                structureKind = .directAppBundle
            }

            let plistDict = extractPlistDictionary(from: archive, entry: chosen.infoEntry)
            let fallbackName = chosen.appFolderName.replacingOccurrences(
                of: ".app",
                with: "",
                options: [.caseInsensitive, .anchored, .backwards]
            )
            let displayName = (plistDict?["CFBundleDisplayName"] as? String)
                ?? (plistDict?["CFBundleName"] as? String)
                ?? fallbackName
            let bundleId = (plistDict?["CFBundleIdentifier"] as? String) ?? ""
            let shortVersion = (plistDict?["CFBundleShortVersionString"] as? String) ?? ""
            let buildVersion = (plistDict?["CFBundleVersion"] as? String) ?? ""
            let minOS = (plistDict?["MinimumOSVersion"] as? String) ?? ""
            let execName = (plistDict?["CFBundleExecutable"] as? String) ?? ""

            var hasSignature = false
            var plugInNames = Set<String>()
            var hasWatch = false

            for entry in entries {
                let norm = normalizePath(entry.path)
                guard norm.hasPrefix(chosen.appPrefix) else { continue }
                let relative = String(norm.dropFirst(chosen.appPrefix.count))

                if relative.hasPrefix("_CodeSignature/")
                    || relative == "_CodeSignature"
                    || relative == "embedded.mobileprovision"
                    || relative.hasPrefix("SC_Info/") {
                    hasSignature = true
                }

                if relative.hasPrefix("PlugIns/") {
                    let sub = String(relative.dropFirst("PlugIns/".count))
                    if let firstSegment = sub.split(separator: "/").first, !firstSegment.isEmpty {
                        plugInNames.insert(String(firstSegment))
                    }
                }

                if relative.hasPrefix("Watch/") || relative.hasPrefix("WatchPlaceholder/") {
                    hasWatch = true
                }
            }

            let iconData = extractPreviewIconData(
                from: archive,
                entries: entries,
                appPrefix: chosen.appPrefix,
                plist: plistDict
            )

            return ZipInspectionResult(
                sourceURL: resolvedURL,
                sourceFileName: fileName,
                sourceFileSize: fileSize,
                structureKind: structureKind,
                appFolderName: chosen.appFolderName,
                appEntryPrefix: chosen.appPrefix,
                wrappedIPAEntryPath: nil,
                wrappedIPAUncompressedSize: nil,
                displayName: displayName,
                bundleIdentifier: bundleId,
                shortVersion: shortVersion,
                buildVersion: buildVersion,
                minimumOSVersion: minOS,
                executableName: execName,
                hasCodeSignature: hasSignature,
                plugInsCount: plugInNames.count,
                hasWatchApp: hasWatch,
                iconPNGData: iconData
            )
        }

        // 2. Nếu không thấy *.app -> kiểm tra có file *.ipa lồng bên trong ZIP không (ví dụ artifact GitHub Actions)
        let ipaEntries = entries
            .filter { entry in
                entry.type == .file && normalizePath(entry.path).lowercased().hasSuffix(".ipa")
            }
            .sorted { $0.uncompressedSize > $1.uncompressedSize }

        if let wrappedIPA = ipaEntries.first {
            let ipaName = URL(fileURLWithPath: wrappedIPA.path).deletingPathExtension().lastPathComponent
            return ZipInspectionResult(
                sourceURL: resolvedURL,
                sourceFileName: fileName,
                sourceFileSize: fileSize,
                structureKind: .wrappedIPA,
                appFolderName: nil,
                appEntryPrefix: nil,
                wrappedIPAEntryPath: wrappedIPA.path,
                wrappedIPAUncompressedSize: Int64(clamping: wrappedIPA.uncompressedSize),
                displayName: ipaName.isEmpty ? "Ứng dụng trong ZIP" : ipaName,
                bundleIdentifier: "Đọc tự động khi đóng gói lại",
                shortVersion: "",
                buildVersion: "",
                minimumOSVersion: "",
                executableName: "",
                hasCodeSignature: false,
                plugInsCount: 0,
                hasWatchApp: false,
                iconPNGData: nil
            )
        }

        // 3. Không có .app cũng không có .ipa
        return ZipInspectionResult(
            sourceURL: resolvedURL,
            sourceFileName: fileName,
            sourceFileSize: fileSize,
            structureKind: .invalid,
            appFolderName: nil,
            appEntryPrefix: nil,
            wrappedIPAEntryPath: nil,
            wrappedIPAUncompressedSize: nil,
            displayName: "Không nhận diện được",
            bundleIdentifier: "",
            shortVersion: "",
            buildVersion: "",
            minimumOSVersion: "",
            executableName: "",
            hasCodeSignature: false,
            plugInsCount: 0,
            hasWatchApp: false,
            iconPNGData: nil
        )
    }

    private static func normalizePath(_ path: String) -> String {
        var result = path.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("/") {
            result.removeFirst()
        }
        return result
    }

    private static func shouldIgnoreEntry(_ normalizedPath: String) -> Bool {
        if normalizedPath.isEmpty { return true }
        let parts = normalizedPath.split(separator: "/")
        for part in parts {
            if part == "__MACOSX" || part == ".DS_Store" || part.hasPrefix("._") {
                return true
            }
        }
        return false
    }

    private static func extractPlistDictionary(from archive: Archive, entry: Entry) -> [String: Any]? {
        var data = Data()
        do {
            _ = try archive.extract(entry, skipCRC32: true) { chunk in
                data.append(chunk)
            }
            let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            return obj as? [String: Any]
        } catch {
            return nil
        }
    }

    private static func extractPreviewIconData(
        from archive: Archive,
        entries: [Entry],
        appPrefix: String,
        plist: [String: Any]?
    ) -> Data? {
        var iconHints: [String] = []
        if let icons = plist?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String] {
            iconHints.append(contentsOf: files)
        }
        if let legacyFiles = plist?["CFBundleIconFiles"] as? [String] {
            iconHints.append(contentsOf: legacyFiles)
        }

        // Chỉ lấy file PNG nằm trực tiếp trong cấp 1 của thư mục .app
        let topLevelPNGs = entries.filter { entry in
            guard entry.type == .file else { return false }
            let norm = normalizePath(entry.path)
            guard norm.hasPrefix(appPrefix) else { return false }
            let relative = String(norm.dropFirst(appPrefix.count))
            guard !relative.contains("/"), relative.lowercased().hasSuffix(".png") else {
                return false
            }
            let lower = relative.lowercased()
            if lower.contains("appicon") || lower.contains("icon") {
                return true
            }
            return iconHints.contains { hint in
                !hint.isEmpty && lower.hasPrefix(hint.lowercased())
            }
        }

        // Ưu tiên file icon dung lượng lớn hơn (nhưng dưới 4MB) để rõ nét
        let sortedIcons = topLevelPNGs
            .filter { $0.uncompressedSize > 0 && $0.uncompressedSize < 4 * 1024 * 1024 }
            .sorted { $0.uncompressedSize > $1.uncompressedSize }

        for entry in sortedIcons.prefix(6) {
            var data = Data()
            if (try? archive.extract(entry, skipCRC32: true) { data.append($0) }) != nil,
               UIImage(data: data) != nil {
                return data
            }
        }
        return nil
    }
}
