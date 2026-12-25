import Foundation
import ZIPFoundation

enum IPAConverter {
    static func convert(
        inspection: ZipInspectionResult,
        options: IPAConversionOptions,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) throws -> ConversionSummary {
        guard inspection.isValid else {
            throw Zip2IPAError.appBundleNotFound
        }

        let startTime = Date()
        let fileManager = FileManager.default
        let sourceURL = inspection.sourceURL.resolvingSymlinksInPath().standardizedFileURL

        let baseNameRaw = options.outputFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalBaseName = ZipInspectionResult.sanitizeFileName(
            baseNameRaw.isEmpty ? inspection.suggestedOutputBaseName : baseNameRaw
        )

        let destinationURL = try ExportedStorage.makeUniqueDestinationURL(baseName: finalBaseName)

        // FAST PATH: không cần giải nén / đóng gói lại
        if !options.needsRepackaging(for: inspection) {
            if inspection.structureKind == .standardPayload {
                onProgress(0.25, "Đang chuyển đổi nhanh sang .ipa...")
                try fileManager.copyItem(at: sourceURL, to: destinationURL)
                onProgress(1.0, "Hoàn tất!")

                let item = try ExportedStorage.buildItem(for: destinationURL)
                return ConversionSummary(
                    exportedItem: item,
                    usedFastPath: true,
                    removedSignatureItems: 0,
                    removedExtensionsCount: 0,
                    updatedMetadata: false,
                    restoredExecutablePermission: false,
                    durationSeconds: Date().timeIntervalSince(startTime)
                )
            } else if inspection.structureKind == .wrappedIPA,
                      let wrappedPath = inspection.wrappedIPAEntryPath {
                onProgress(0.15, "Đang trích xuất file .ipa từ bên trong ZIP...")
                let archive = try Archive(url: sourceURL, accessMode: .read)
                guard let ipaEntry = archive[wrappedPath] else {
                    throw Zip2IPAError.appBundleNotFound
                }

                let progress = Progress()
                let observation = progress.observe(\.fractionCompleted, options: [.new]) { prog, _ in
                    let pct = 0.15 + prog.fractionCompleted * 0.80
                    onProgress(min(pct, 0.95), "Đang trích xuất .ipa (\(Int(prog.fractionCompleted * 100))%)...")
                }
                defer { observation.invalidate() }

                _ = try archive.extract(ipaEntry, to: destinationURL, skipCRC32: false, progress: progress)
                onProgress(1.0, "Hoàn tất!")

                let item = try ExportedStorage.buildItem(for: destinationURL)
                return ConversionSummary(
                    exportedItem: item,
                    usedFastPath: true,
                    removedSignatureItems: 0,
                    removedExtensionsCount: 0,
                    updatedMetadata: false,
                    restoredExecutablePermission: false,
                    durationSeconds: Date().timeIntervalSince(startTime)
                )
            }
        }

        // FULL REPACKAGE PATH
        let workDir = fileManager.temporaryDirectory
            .appendingPathComponent("Zip2IPA_\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL

        try fileManager.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: workDir)
        }

        let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)

        // Bước 1: Giải nén nguồn
        if inspection.structureKind == .wrappedIPA, let wrappedPath = inspection.wrappedIPAEntryPath {
            onProgress(0.08, "Đang lấy file .ipa lồng bên trong ZIP...")
            let innerIPA = workDir.appendingPathComponent("inner.ipa")
            let archive = try Archive(url: sourceURL, accessMode: .read)
            guard let ipaEntry = archive[wrappedPath] else {
                throw Zip2IPAError.appBundleNotFound
            }
            _ = try archive.extract(ipaEntry, to: innerIPA, skipCRC32: false)

            onProgress(0.18, "Đang giải nén gói ứng dụng...")
            try unzipWithProgress(
                source: innerIPA,
                destination: extractDir,
                progressStart: 0.18,
                progressSpan: 0.30,
                label: "Đang giải nén",
                onProgress: onProgress
            )
        } else {
            onProgress(0.05, "Đang giải nén tệp ZIP...")
            try unzipWithProgress(
                source: sourceURL,
                destination: extractDir,
                progressStart: 0.05,
                progressSpan: 0.42,
                label: "Đang giải nén",
                onProgress: onProgress
            )
        }

        // Bước 2: Tìm thư mục *.app hợp lệ ở độ sâu nông nhất
        onProgress(0.50, "Đang chuẩn hóa cấu trúc Payload/*.app...")
        guard let foundAppURL = findShallowestAppBundle(in: extractDir) else {
            throw Zip2IPAError.appBundleNotFound
        }

        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        let payloadDir = stageDir.appendingPathComponent("Payload", isDirectory: true)
        try fileManager.createDirectory(at: payloadDir, withIntermediateDirectories: true)

        let stagedAppURL = payloadDir.appendingPathComponent(foundAppURL.lastPathComponent, isDirectory: true)
        try fileManager.moveItem(at: foundAppURL, to: stagedAppURL)

        // Bước 3: Dọn tệp rác macOS (.DS_Store, __MACOSX)
        removeJunkFiles(in: stagedAppURL)

        // Bước 4: Xóa PlugIns / Watch nếu người dùng chọn
        var removedExtensions = 0
        if options.removePlugInsAndWatch {
            onProgress(0.56, "Đang gỡ bỏ PlugIns / Watch Extensions...")
            removedExtensions = removeOptionalExtensions(in: stagedAppURL)
        }

        // Bước 5: Xóa chữ ký cũ (_CodeSignature, embedded.mobileprovision, SC_Info)
        var removedSignatures = 0
        if options.removeCodeSignature {
            onProgress(0.60, "Đang xóa chữ ký số cũ...")
            removedSignatures = removeOldCodeSignatures(in: stagedAppURL)
        }

        // Bước 6: Cập nhật Info.plist nếu có yêu cầu
        var updatedMetadata = false
        let infoPlistURL = stagedAppURL.appendingPathComponent("Info.plist")
        var executableName = inspection.executableName

        if fileManager.fileExists(atPath: infoPlistURL.path) {
            let plistData = try Data(contentsOf: infoPlistURL)
            var format = PropertyListSerialization.PropertyListFormat.binary
            guard var plistDict = try PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: &format
            ) as? [String: Any] else {
                throw Zip2IPAError.plistReadFailed
            }

            if executableName.isEmpty, let exec = plistDict["CFBundleExecutable"] as? String {
                executableName = exec
            }

            if options.modifyMetadata {
                let newName = options.customDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !newName.isEmpty {
                    plistDict["CFBundleDisplayName"] = newName
                    plistDict["CFBundleName"] = newName
                    updatedMetadata = true
                }

                let newBundleId = options.customBundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
                if !newBundleId.isEmpty {
                    plistDict["CFBundleIdentifier"] = newBundleId
                    updatedMetadata = true
                }

                let newVersion = options.customShortVersion.trimmingCharacters(in: .whitespacesAndNewlines)
                if !newVersion.isEmpty {
                    plistDict["CFBundleShortVersionString"] = newVersion
                    updatedMetadata = true
                }
            }

            if options.enableFileSharing {
                plistDict["UIFileSharingEnabled"] = true
                plistDict["LSSupportsOpeningDocumentsInPlace"] = true
                updatedMetadata = true
            }

            if updatedMetadata {
                onProgress(0.64, "Đang ghi lại tệp Info.plist...")
                let serialized = try PropertyListSerialization.data(
                    fromPropertyList: plistDict,
                    format: format,
                    options: 0
                )
                try serialized.write(to: infoPlistURL, options: .atomic)
            }
        }

        // Bước 7: Đảm bảo quyền thực thi 0755 cho file binary chính & dylib/framework
        onProgress(0.66, "Đang kiểm tra quyền thực thi (chmod 0755)...")
        let restoredExec = ensureExecutablePermissions(in: stagedAppURL, mainExecutableName: executableName)

        // Bước 8: Đóng gói Payload thành tệp .ipa chuẩn
        onProgress(0.68, "Đang đóng gói tệp .ipa...")
        let tempOutputIPA = workDir.appendingPathComponent("output.ipa")
        try zipWithProgress(
            source: payloadDir,
            destination: tempOutputIPA,
            compressionMethod: options.compressionMode.zipMethod,
            progressStart: 0.68,
            progressSpan: 0.28,
            onProgress: onProgress
        )

        onProgress(0.97, "Đang lưu tệp .ipa vào thư viện...")
        try fileManager.moveItem(at: tempOutputIPA, to: destinationURL)
        onProgress(1.0, "Hoàn tất!")

        let exportedItem = try ExportedStorage.buildItem(for: destinationURL)
        return ConversionSummary(
            exportedItem: exportedItem,
            usedFastPath: false,
            removedSignatureItems: removedSignatures,
            removedExtensionsCount: removedExtensions,
            updatedMetadata: updatedMetadata,
            restoredExecutablePermission: restoredExec,
            durationSeconds: Date().timeIntervalSince(startTime)
        )
    }

    private static func unzipWithProgress(
        source: URL,
        destination: URL,
        progressStart: Double,
        progressSpan: Double,
        label: String,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) throws {
        let progress = Progress()
        let observation = progress.observe(\.fractionCompleted, options: [.new]) { prog, _ in
            let current = progressStart + prog.fractionCompleted * progressSpan
            onProgress(min(current, progressStart + progressSpan), "\(label) (\(Int(prog.fractionCompleted * 100))%)...")
        }
        defer { observation.invalidate() }

        try FileManager.default.unzipItem(
            at: source.resolvingSymlinksInPath().standardizedFileURL,
            to: destination.resolvingSymlinksInPath().standardizedFileURL,
            skipCRC32: false,
            progress: progress
        )
    }

    private static func zipWithProgress(
        source: URL,
        destination: URL,
        compressionMethod: CompressionMethod,
        progressStart: Double,
        progressSpan: Double,
        onProgress: @escaping @Sendable (Double, String) -> Void
    ) throws {
        let progress = Progress()
        let observation = progress.observe(\.fractionCompleted, options: [.new]) { prog, _ in
            let current = progressStart + prog.fractionCompleted * progressSpan
            onProgress(min(current, progressStart + progressSpan), "Đang đóng gói .ipa (\(Int(prog.fractionCompleted * 100))%)...")
        }
        defer { observation.invalidate() }

        try FileManager.default.zipItem(
            at: source.resolvingSymlinksInPath().standardizedFileURL,
            to: destination.resolvingSymlinksInPath().standardizedFileURL,
            shouldKeepParent: true,
            compressionMethod: compressionMethod,
            progress: progress
        )
    }

    private static func findShallowestAppBundle(in rootDir: URL) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: rootDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            return nil
        }

        var found: [(url: URL, depth: Int)] = []
        let rootDepth = rootDir.pathComponents.count

        for case let itemURL as URL in enumerator {
            let name = itemURL.lastPathComponent
            if name == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            guard name.lowercased().hasSuffix(".app") else { continue }

            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: itemURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }

            let infoPlist = itemURL.appendingPathComponent("Info.plist")
            if fileManager.fileExists(atPath: infoPlist.path) {
                let depth = itemURL.pathComponents.count - rootDepth
                found.append((itemURL, depth))
            }
            // Không tìm sâu thêm bên trong 1 gói .app đã thấy
            enumerator.skipDescendants()
        }

        found.sort { lhs, rhs in
            let lhsInPayload = lhs.url.deletingLastPathComponent().lastPathComponent == "Payload"
            let rhsInPayload = rhs.url.deletingLastPathComponent().lastPathComponent == "Payload"
            if lhsInPayload != rhsInPayload {
                return lhsInPayload
            }
            return lhs.depth < rhs.depth
        }

        return found.first?.url
    }

    private static func removeJunkFiles(in appURL: URL) {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: appURL, includingPropertiesForKeys: nil) else {
            return
        }
        var toDelete: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if name == ".DS_Store" || name == "__MACOSX" || name.hasPrefix("._") {
                toDelete.append(url)
            }
        }
        for url in toDelete {
            try? fileManager.removeItem(at: url)
        }
    }

    private static func removeOptionalExtensions(in appURL: URL) -> Int {
        let fileManager = FileManager.default
        let targets = ["PlugIns", "Watch", "WatchPlaceholder", "Extensions", "com.apple.WatchPlaceholder"]
        var removed = 0

        for folderName in targets {
            let targetURL = appURL.appendingPathComponent(folderName)
            if fileManager.fileExists(atPath: targetURL.path) {
                if let subItems = try? fileManager.contentsOfDirectory(atPath: targetURL.path) {
                    removed += max(subItems.count, 1)
                } else {
                    removed += 1
                }
                try? fileManager.removeItem(at: targetURL)
            }
        }
        return removed
    }

    private static func removeOldCodeSignatures(in appURL: URL) -> Int {
        let fileManager = FileManager.default
        var removedCount = 0

        let rootTargets = ["_CodeSignature", "embedded.mobileprovision", "SC_Info", "CodeResources"]
        for name in rootTargets {
            let target = appURL.appendingPathComponent(name)
            if fileManager.fileExists(atPath: target.path) {
                if (try? fileManager.removeItem(at: target)) != nil {
                    removedCount += 1
                }
            }
        }

        // Xóa thêm _CodeSignature / embedded.mobileprovision bên trong Frameworks & PlugIns nếu còn
        let subContainers = ["Frameworks", "PlugIns", "Extensions", "Watch"]
        for containerName in subContainers {
            let containerURL = appURL.appendingPathComponent(containerName)
            guard let items = try? fileManager.contentsOfDirectory(
                at: containerURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ) else {
                continue
            }

            for item in items {
                for sigName in ["_CodeSignature", "embedded.mobileprovision"] {
                    let sigTarget = item.appendingPathComponent(sigName)
                    if fileManager.fileExists(atPath: sigTarget.path) {
                        if (try? fileManager.removeItem(at: sigTarget)) != nil {
                            removedCount += 1
                        }
                    }
                }
            }
        }

        return removedCount
    }

    private static func ensureExecutablePermissions(in appURL: URL, mainExecutableName: String) -> Bool {
        let fileManager = FileManager.default
        var updatedAny = false

        func ensureExecBit(at fileURL: URL) {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
                return
            }
            if let attrs = try? fileManager.attributesOfItem(atPath: fileURL.path),
               let posix = attrs[.posixPermissions] as? NSNumber {
                let mode = posix.intValue
                if (mode & 0o111) == 0 {
                    try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
                    updatedAny = true
                }
            } else {
                try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
                updatedAny = true
            }
        }

        if !mainExecutableName.isEmpty {
            ensureExecBit(at: appURL.appendingPathComponent(mainExecutableName))
        }

        // Kiểm tra thêm binary bên trong Frameworks/*.framework & Frameworks/*.dylib
        let frameworksURL = appURL.appendingPathComponent("Frameworks")
        if let items = try? fileManager.contentsOfDirectory(at: frameworksURL, includingPropertiesForKeys: nil) {
            for item in items {
                let ext = item.pathExtension.lowercased()
                if ext == "dylib" {
                    ensureExecBit(at: item)
                } else if ext == "framework" {
                    let fwName = item.deletingPathExtension().lastPathComponent
                    ensureExecBit(at: item.appendingPathComponent(fwName))
                }
            }
        }

        return updatedAny
    }
}
