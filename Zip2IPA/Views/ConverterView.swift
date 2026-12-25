import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct BatchFailureItem: Identifiable, Sendable {
    let id = UUID()
    let fileName: String
    let reason: String
}

struct BatchConversionReport: Sendable {
    let succeeded: [ExportedIPAItem]
    let failed: [BatchFailureItem]
    let durationSeconds: Double
}

struct ConverterView: View {
    @ObservedObject var storage: ExportedStorage
    @Binding var incomingExternalURL: URL?

    @AppStorage("autoConvertOnShare") private var autoConvertOnShare: Bool = true
    @AppStorage("autoOpenShareSheet") private var autoOpenShareSheet: Bool = true
    @AppStorage("keepOriginalFileName") private var keepOriginalFileName: Bool = true

    @State private var showFileImporter = false
    @State private var isInspecting = false
    @State private var inspection: ZipInspectionResult?
    @State private var stagedInputURL: URL?

    @State private var options = IPAConversionOptions()

    @State private var isConverting = false
    @State private var conversionProgress: Double = 0
    @State private var conversionStatus: String = ""

    @State private var lastSummary: ConversionSummary?
    @State private var lastBatchReport: BatchConversionReport?
    @State private var errorMessage: String?
    @State private var showErrorAlert = false

    @State private var shareFile: ShareableFile?
    @State private var exportDocument: IPAExportDocument?
    @State private var exportFileName: String = ""
    @State private var showFileExporter = false
    @State private var exportNotice: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    importSection
                    expressShareCard

                    if isInspecting {
                        inspectingCard
                    } else if let inspection {
                        inspectionCard(inspection)

                        if inspection.isValid {
                            optionsCard(inspection)
                            convertActionSection(inspection)
                        }
                    } else if isConverting {
                        batchProgressCard
                    } else if lastBatchReport == nil {
                        quickGuideCard
                    }

                    if let batchReport = lastBatchReport {
                        batchResultCard(batchReport)
                    }

                    if let summary = lastSummary {
                        resultCard(summary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Zip2IPA")
            .navigationBarTitleDisplayMode(.large)
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.zip, .ipaArchive, .data],
                allowsMultipleSelection: true
            ) { result in
                handleFileImporterResult(result)
            }
            .fileExporter(
                isPresented: $showFileExporter,
                document: exportDocument,
                contentType: .ipaArchive,
                defaultFilename: exportFileName
            ) { result in
                switch result {
                case .success:
                    exportNotice = "Đã lưu tệp .ipa vào ứng dụng Tệp (Files)."
                case .failure(let error):
                    errorMessage = error.localizedDescription
                    showErrorAlert = true
                }
            }
            .sheet(item: $shareFile) { item in
                ActivityShareSheet(fileURL: item.url)
            }
            .alert("Có lỗi xảy ra", isPresented: $showErrorAlert) {
                Button("Đóng", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "Không rõ nguyên nhân.")
            }
            .onAppear {
                consumeIncomingExternalURLIfNeeded()
            }
            .onChange(of: incomingExternalURL) { _ in
                consumeIncomingExternalURLIfNeeded()
            }
        }
    }

    // MARK: - Sections

    private var importSection: some View {
        Button {
            showFileImporter = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 52, height: 52)
                    Image(systemName: inspection == nil ? "doc.zipper" : "arrow.triangle.2.circlepath")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(.accentColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(inspection == nil ? "Chọn 1 hoặc nhiều tệp .ZIP / .IPA" : "Chọn tệp khác")
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text("Hoặc bấm Chia sẻ (Share) trên file .zip từ Safari / Telegram / Tệp -> chọn Zip2IPA")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .disabled(isInspecting || isConverting)
    }

    private var expressShareCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .foregroundColor(.orange)
                Text("Tối ưu khi mở từ mục Chia sẻ (Share)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }

            Toggle(isOn: $autoConvertOnShare) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tự động chuyển sang .IPA ngay")
                        .font(.subheadline)
                    Text("Khi bạn Share file .zip vào Zip2IPA, app sẽ tự chuyển luôn không cần bấm thêm.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if autoConvertOnShare {
                Toggle(isOn: $autoOpenShareSheet) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tự bật bảng Chia sẻ để ký ngay")
                            .font(.subheadline)
                        Text("Chuyển xong tự mở Share Sheet để gửi thẳng sang ESign, Feather, SideStore, LC Sign...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .disabled(isConverting)
    }

    private var inspectingCard: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text("Đang phân tích cấu trúc tệp ZIP...")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var batchProgressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(conversionStatus.isEmpty ? "Đang chuyển hàng loạt..." : conversionStatus)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text("\(Int(conversionProgress * 100))%")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundColor(.accentColor)
            }
            ProgressView(value: conversionProgress, total: 1.0)
                .tint(.accentColor)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func inspectionCard(_ info: ZipInspectionResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                appIconView(info)

                VStack(alignment: .leading, spacing: 4) {
                    Text(info.displayName)
                        .font(.headline)
                        .lineLimit(2)

                    if !info.bundleIdentifier.isEmpty {
                        Text(info.bundleIdentifier)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        if !info.shortVersion.isEmpty {
                            let verText = info.buildVersion.isEmpty
                                ? "v\(info.shortVersion)"
                                : "v\(info.shortVersion) (\(info.buildVersion))"
                            infoPill(verText, color: .blue)
                        }
                        infoPill(
                            ByteCountFormatter.string(fromByteCount: info.sourceFileSize, countStyle: .file),
                            color: .gray
                        )
                    }
                    .padding(.top, 2)
                }

                Spacer()
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(structureColor(info.structureKind))
                        .frame(width: 9, height: 9)
                    Text(info.structureKind.rawValue)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                }

                Text(info.structureKind.shortDescription)
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text("Tệp nguồn: \(info.sourceFileName)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            if info.isValid && info.structureKind != .wrappedIPA {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        infoPill(
                            info.hasCodeSignature ? "Có chữ ký cũ" : "Chưa ký (Unsigned)",
                            color: info.hasCodeSignature ? .orange : .green
                        )
                        if info.plugInsCount > 0 {
                            infoPill("\(info.plugInsCount) PlugIns", color: .purple)
                        }
                        if info.hasWatchApp {
                            infoPill("Có Watch App", color: .indigo)
                        }
                        if !info.minimumOSVersion.isEmpty {
                            infoPill("iOS \(info.minimumOSVersion)+", color: .teal)
                        }
                    }
                }
            }

            if info.hasAppleSystemBundleID {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("Bundle ID đang dùng tiền tố hệ thống `com.apple.*`. Một số công cụ ký trên iPhone có thể từ chối nếu không đổi Bundle ID.")
                            .font(.caption)
                            .foregroundColor(.primary)
                    }

                    Button {
                        options.modifyMetadata = true
                        options.customBundleIdentifier = info.suggestedSafeBundleID
                    } label: {
                        Label("Đổi nhanh sang \(info.suggestedSafeBundleID)", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundColor(.orange)
                            .background(
                                Capsule().fill(Color.orange.opacity(0.16))
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private func optionsCard(_ info: ZipInspectionResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tùy chọn trước khi xuất .IPA")
                .font(.headline)

            // Tên tệp đầu ra
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Tên tệp .ipa xuất ra")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }

                HStack {
                    TextField("Tên tệp (không cần .ipa)", text: $options.outputFileName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text(".ipa")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )

                // Nút chọn nhanh giữa tên file gốc và tên app trong Info.plist
                HStack(spacing: 8) {
                    Button {
                        keepOriginalFileName = true
                        options.outputFileName = info.originalFileBaseName
                    } label: {
                        Text("Tên gốc: \(info.originalFileBaseName)")
                            .font(.caption2.weight(.medium))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .foregroundColor(options.outputFileName == info.originalFileBaseName ? .white : .accentColor)
                            .background(
                                Capsule().fill(
                                    options.outputFileName == info.originalFileBaseName
                                        ? Color.accentColor
                                        : Color.accentColor.opacity(0.14)
                                )
                            )
                    }
                    .buttonStyle(.plain)

                    if info.appMetadataBaseName != info.originalFileBaseName {
                        Button {
                            keepOriginalFileName = false
                            options.outputFileName = info.appMetadataBaseName
                        } label: {
                            Text("Tên App: \(info.appMetadataBaseName)")
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .foregroundColor(options.outputFileName == info.appMetadataBaseName ? .white : .secondary)
                                .background(
                                    Capsule().fill(
                                        options.outputFileName == info.appMetadataBaseName
                                            ? Color.accentColor
                                            : Color(.tertiarySystemFill)
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            Toggle(isOn: $options.removeCodeSignature) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Xóa chữ ký cũ (_CodeSignature)")
                        .font(.subheadline.weight(.medium))
                    Text("Chỉ đóng gói lại nếu tệp có chữ ký cũ; tệp Unsigned giữ tốc độ Fast Convert.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Toggle(isOn: $options.removePlugInsAndWatch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Xóa PlugIns / Watch / Extensions")
                        .font(.subheadline.weight(.medium))
                    Text("Giúp tránh lỗi vượt quá 3 App ID khi ký bằng tài khoản Apple ID miễn phí.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Toggle(isOn: $options.enableFileSharing) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mở thư mục ứng dụng trong Tệp (Files)")
                        .font(.subheadline.weight(.medium))
                    Text("Bật UIFileSharingEnabled để truy cập dữ liệu app trong ứng dụng Tệp.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            Toggle(isOn: $options.modifyMetadata) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sửa nhanh Tên App / Bundle ID / Version")
                        .font(.subheadline.weight(.medium))
                    Text("Hữu ích khi muốn đổi tên hiển thị, đổi com.apple.* hoặc cài song song 2 bản app.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if options.modifyMetadata {
                VStack(spacing: 10) {
                    labeledField(
                        title: "Tên hiển thị (CFBundleDisplayName)",
                        placeholder: info.displayName,
                        text: $options.customDisplayName
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Bundle ID (CFBundleIdentifier)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("+ .clone") {
                                let base = options.customBundleIdentifier.isEmpty
                                    ? info.bundleIdentifier
                                    : options.customBundleIdentifier
                                if !base.isEmpty && !base.hasSuffix(".clone") {
                                    options.customBundleIdentifier = "\(base).clone"
                                }
                            }
                            .font(.caption.weight(.semibold))
                        }
                        TextField(info.bundleIdentifier.isEmpty ? "com.example.app" : info.bundleIdentifier, text: $options.customBundleIdentifier)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                    }

                    labeledField(
                        title: "Phiên bản (CFBundleShortVersionString)",
                        placeholder: info.shortVersion.isEmpty ? "1.0.0" : info.shortVersion,
                        text: $options.customShortVersion
                    )
                }
                .padding(.top, 4)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Mức nén đóng gói")
                    .font(.subheadline.weight(.medium))

                Picker("Mức nén", selection: $options.compressionMode) {
                    ForEach(IPACompressionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(options.compressionMode.detailText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            let repack = options.needsRepackaging(for: info)
            HStack(spacing: 8) {
                Image(systemName: repack ? "wrench.and.screwdriver.fill" : "bolt.fill")
                    .foregroundColor(repack ? .blue : .green)
                Text(
                    repack
                        ? "Chế độ: Đóng gói chuẩn hóa Payload/*.app & tự cấp quyền thực thi (0755)."
                        : "Chế độ siêu tốc: Chuyển thẳng sang .ipa trong chưa tới 1 giây."
                )
                .font(.caption)
                .foregroundColor(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill((repack ? Color.blue : Color.green).opacity(0.09))
            )
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .disabled(isConverting)
    }

    private func convertActionSection(_ info: ZipInspectionResult) -> some View {
        VStack(spacing: 12) {
            if isConverting {
                batchProgressCard
            } else {
                Button {
                    startConversion(info, autoOpenShare: false)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.headline)
                        Text("Xuất tệp .IPA để ký trên iPhone")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundColor(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func resultCard(_ summary: ConversionSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title2)
                    .foregroundColor(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Xuất tệp .IPA thành công!")
                        .font(.headline)
                    Text(summary.exportedItem.fileName)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("• Dung lượng: \(summary.exportedItem.formattedSize) • Thời gian: \(String(format: "%.2f giây", summary.durationSeconds))")
                if summary.usedFastPath {
                    Text("• Đã dùng chuyển đổi siêu tốc (Fast Convert).")
                } else {
                    Text("• Đã chuẩn hóa cấu trúc Payload/*.app.")
                    if summary.removedSignatureItems > 0 {
                        Text("• Đã dọn \(summary.removedSignatureItems) thành phần chữ ký cũ.")
                    }
                    if summary.removedExtensionsCount > 0 {
                        Text("• Đã gỡ \(summary.removedExtensionsCount) PlugIns / Watch Extensions.")
                    }
                    if summary.updatedMetadata {
                        Text("• Đã cập nhật Info.plist theo tùy chọn.")
                    }
                    if summary.restoredExecutablePermission {
                        Text("• Đã tự động khôi phục quyền thực thi 0755 cho tệp binary.")
                    }
                }
            }
            .font(.caption)
            .foregroundColor(.secondary)

            HStack(spacing: 10) {
                Button {
                    shareFile = ShareableFile(url: summary.exportedItem.fileURL)
                } label: {
                    Label("Chia sẻ sang App ký", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundColor(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.green)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    exportDocument = IPAExportDocument(sourceURL: summary.exportedItem.fileURL)
                    exportFileName = summary.exportedItem.fileURL.deletingPathExtension().lastPathComponent
                    showFileExporter = true
                } label: {
                    Label("Lưu vào Tệp", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundColor(.accentColor)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.14))
                        )
                }
                .buttonStyle(.plain)
            }

            if let notice = exportNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundColor(.green)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.green.opacity(0.35), lineWidth: 1)
        )
    }

    private func batchResultCard(_ report: BatchConversionReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: report.failed.isEmpty ? "checkmark.seal.fill" : "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(report.failed.isEmpty ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hoàn tất chuyển đổi hàng loạt")
                        .font(.headline)
                    Text("Thành công: \(report.succeeded.count) • Lỗi: \(report.failed.count) • \(String(format: "%.1f giây", report.durationSeconds))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            if !report.succeeded.isEmpty {
                VStack(spacing: 8) {
                    ForEach(report.succeeded) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.fileName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(item.formattedSize)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button {
                                shareFile = ShareableFile(url: item.fileURL)
                            } label: {
                                Label("Ký / Share", systemImage: "square.and.arrow.up")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .foregroundColor(.white)
                                    .background(Capsule().fill(Color.green))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color(.tertiarySystemGroupedBackground))
                        )
                    }
                }
            }

            if !report.failed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tệp gặp lỗi:")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.red)
                    ForEach(report.failed) { fail in
                        Text("• \(fail.fileName): \(fail.reason)")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    private var quickGuideCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quy trình 2 chạm siêu nhanh")
                .font(.headline)

            guideRow(
                icon: "square.and.arrow.up.circle.fill",
                title: "1. Tải file .zip -> bấm Chia sẻ -> chọn Zip2IPA",
                detail: "Zip2IPA xuất hiện ngay trong hàng ứng dụng của mục Chia sẻ từ Safari, Telegram, Tệp (Files)..."
            )
            guideRow(
                icon: "bolt.circle.fill",
                title: "2. Tự chuyển sang .ipa & mở ngay bảng Ký",
                detail: "Giữ nguyên tên tệp gốc (như v3, v4, SONIC_NoKey_v3), chuyển trong chưa tới 1 giây và mở bảng Share để gửi thẳng sang ESign / Feather / SideStore / LC Sign."
            )
            guideRow(
                icon: "square.stack.3d.up.fill",
                title: "Chuyển hàng loạt & chuẩn hóa mọi loại ZIP",
                detail: "Chọn nhiều tệp .zip cùng lúc, hoặc tùy biến xóa chữ ký cũ, sửa Bundle ID `com.apple.*`, khôi phục quyền thực thi 0755."
            )
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    // MARK: - Helpers

    private func appIconView(_ info: ZipInspectionResult) -> some View {
        Group {
            if let data = info.iconPNGData, let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.accentColor, Color.blue.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: info.isValid ? "shippingbox.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: 60, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func infoPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundColor(color)
            .background(
                Capsule()
                    .fill(color.opacity(0.14))
            )
    }

    private func structureColor(_ kind: ZipStructureKind) -> Color {
        switch kind {
        case .standardPayload, .wrappedIPA:
            return .green
        case .nestedPayload, .directAppBundle:
            return .orange
        case .invalid:
            return .red
        }
    }

    private func labeledField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(.tertiarySystemGroupedBackground))
                )
        }
    }

    private func guideRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Actions

    private func consumeIncomingExternalURLIfNeeded() {
        guard let url = incomingExternalURL else { return }
        incomingExternalURL = nil
        importURL(url, fromExternalShare: true)
    }

    private func handleFileImporterResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            if urls.count == 1, let first = urls.first {
                importURL(first, fromExternalShare: false)
            } else {
                startBatchConversion(urls: urls)
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
            showErrorAlert = true
        }
    }

    private func importURL(_ externalURL: URL, fromExternalShare: Bool) {
        isInspecting = true
        lastSummary = nil
        lastBatchReport = nil
        exportNotice = nil

        let previousStaged = stagedInputURL
        let preferOriginalName = keepOriginalFileName
        let shouldAutoConvert = fromExternalShare && autoConvertOnShare
        let shouldAutoShare = fromExternalShare && autoOpenShareSheet

        Task.detached(priority: .userInitiated) {
            do {
                let didAccess = externalURL.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        externalURL.stopAccessingSecurityScopedResource()
                    }
                }

                let fileManager = FileManager.default
                let inboxDir = fileManager.temporaryDirectory
                    .appendingPathComponent("Zip2IPA_Input", isDirectory: true)
                    .resolvingSymlinksInPath()
                    .standardizedFileURL

                try fileManager.createDirectory(at: inboxDir, withIntermediateDirectories: true)

                if let prev = previousStaged {
                    try? fileManager.removeItem(at: prev)
                }

                let safeName = externalURL.lastPathComponent.isEmpty ? "input.zip" : externalURL.lastPathComponent
                let localCopy = inboxDir.appendingPathComponent("\(UUID().uuidString)_\(safeName)")
                try fileManager.copyItem(at: externalURL, to: localCopy)

                // Nếu iOS copy file vào Documents/Inbox khi mở từ Share Sheet, dọn ngay để khỏi nhân đôi dung lượng
                if externalURL.path.contains("/Documents/Inbox/") {
                    try? fileManager.removeItem(at: externalURL)
                }

                let inspected = try ZipInspector.inspect(
                    url: localCopy,
                    originalDisplayFileName: safeName
                )

                await MainActor.run {
                    stagedInputURL = localCopy
                    inspection = inspected
                    isInspecting = false

                    var freshOptions = IPAConversionOptions()
                    freshOptions.outputFileName = preferOriginalName
                        ? inspected.originalFileBaseName
                        : inspected.appMetadataBaseName
                    freshOptions.customDisplayName = inspected.displayName
                    freshOptions.customBundleIdentifier = inspected.structureKind == .wrappedIPA ? "" : inspected.bundleIdentifier
                    freshOptions.customShortVersion = inspected.shortVersion
                    freshOptions.removeCodeSignature = true
                    options = freshOptions

                    if shouldAutoConvert && inspected.isValid {
                        startConversion(inspected, autoOpenShare: shouldAutoShare)
                    }
                }
            } catch {
                await MainActor.run {
                    isInspecting = false
                    inspection = nil
                    errorMessage = error.localizedDescription
                    showErrorAlert = true
                }
            }
        }
    }

    private func startConversion(_ info: ZipInspectionResult, autoOpenShare: Bool) {
        isConverting = true
        conversionProgress = 0.02
        conversionStatus = "Đang khởi tạo..."
        lastSummary = nil
        lastBatchReport = nil
        exportNotice = nil

        let currentOptions = options

        Task.detached(priority: .userInitiated) {
            do {
                let summary = try IPAConverter.convert(
                    inspection: info,
                    options: currentOptions
                ) { progress, status in
                    Task { @MainActor in
                        conversionProgress = progress
                        conversionStatus = status
                    }
                }

                await MainActor.run {
                    isConverting = false
                    conversionProgress = 1.0
                    lastSummary = summary
                    storage.reload()

                    if autoOpenShare {
                        shareFile = ShareableFile(url: summary.exportedItem.fileURL)
                    }
                }
            } catch {
                await MainActor.run {
                    isConverting = false
                    errorMessage = error.localizedDescription
                    showErrorAlert = true
                }
            }
        }
    }

    private func startBatchConversion(urls: [URL]) {
        inspection = nil
        lastSummary = nil
        lastBatchReport = nil
        exportNotice = nil
        isConverting = true
        conversionProgress = 0.01
        conversionStatus = "Chuẩn bị chuyển \(urls.count) tệp..."

        let preferOriginalName = keepOriginalFileName
        let total = urls.count

        Task.detached(priority: .userInitiated) {
            let startTime = Date()
            let fileManager = FileManager.default
            var succeeded: [ExportedIPAItem] = []
            var failed: [BatchFailureItem] = []

            let batchDir = fileManager.temporaryDirectory
                .appendingPathComponent("Zip2IPA_Batch_\(UUID().uuidString)", isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
            try? fileManager.createDirectory(at: batchDir, withIntermediateDirectories: true)
            defer {
                try? fileManager.removeItem(at: batchDir)
            }

            for (index, externalURL) in urls.enumerated() {
                let displayName = externalURL.lastPathComponent.isEmpty ? "file_\(index + 1).zip" : externalURL.lastPathComponent
                let baseFraction = Double(index) / Double(max(total, 1))
                let sliceFraction = 1.0 / Double(max(total, 1))

                await MainActor.run {
                    conversionProgress = baseFraction
                    conversionStatus = "Đang xử lý \(index + 1)/\(total): \(displayName)..."
                }

                let didAccess = externalURL.startAccessingSecurityScopedResource()
                defer {
                    if didAccess {
                        externalURL.stopAccessingSecurityScopedResource()
                    }
                }

                do {
                    let tempCopy = batchDir.appendingPathComponent("\(index)_\(displayName)")
                    try fileManager.copyItem(at: externalURL, to: tempCopy)
                    defer { try? fileManager.removeItem(at: tempCopy) }

                    let inspected = try ZipInspector.inspect(
                        url: tempCopy,
                        originalDisplayFileName: displayName
                    )
                    guard inspected.isValid else {
                        failed.append(BatchFailureItem(fileName: displayName, reason: "Không tìm thấy gói .app hoặc .ipa hợp lệ"))
                        continue
                    }

                    var itemOptions = IPAConversionOptions()
                    itemOptions.outputFileName = preferOriginalName
                        ? inspected.originalFileBaseName
                        : inspected.appMetadataBaseName
                    itemOptions.removeCodeSignature = true

                    let summary = try IPAConverter.convert(
                        inspection: inspected,
                        options: itemOptions
                    ) { itemProgress, _ in
                        Task { @MainActor in
                            conversionProgress = baseFraction + itemProgress * sliceFraction
                        }
                    }
                    succeeded.append(summary.exportedItem)
                } catch {
                    failed.append(BatchFailureItem(fileName: displayName, reason: error.localizedDescription))
                }
            }

            let report = BatchConversionReport(
                succeeded: succeeded,
                failed: failed,
                durationSeconds: Date().timeIntervalSince(startTime)
            )

            await MainActor.run {
                isConverting = false
                conversionProgress = 1.0
                lastBatchReport = report
                storage.reload()
            }
        }
    }
}
