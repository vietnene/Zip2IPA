import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var storage: ExportedStorage

    @State private var shareFile: ShareableFile?
    @State private var exportDocument: IPAExportDocument?
    @State private var exportFileName: String = ""
    @State private var showFileExporter = false

    @State private var itemToRename: ExportedIPAItem?
    @State private var renameText: String = ""
    @State private var showRenameAlert = false

    @State private var showDeleteAllConfirm = false
    @State private var errorMessage: String?
    @State private var showErrorAlert = false

    var body: some View {
        NavigationStack {
            Group {
                if storage.items.isEmpty {
                    emptyStateView
                } else {
                    List {
                        Section {
                            HStack {
                                Label("\(storage.items.count) tệp .ipa", systemImage: "shippingbox.fill")
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text(storage.formattedTotalSize)
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        } footer: {
                            Text("Các tệp cũng hiển thị trực tiếp trong ứng dụng Tệp -> Trên iPhone của tôi -> Zip2IPA -> ExportedIPAs.")
                        }

                        Section("Danh sách tệp đã xuất") {
                            ForEach(storage.items) { item in
                                itemRow(item)
                            }
                            .onDelete { offsets in
                                for index in offsets {
                                    storage.delete(storage.items[index])
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Kho IPA")
            .toolbar {
                if !storage.items.isEmpty {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(role: .destructive) {
                            showDeleteAllConfirm = true
                        } label: {
                            Text("Xóa hết")
                                .foregroundColor(.red)
                        }
                    }
                }
            }
            .onAppear {
                storage.reload()
            }
            .sheet(item: $shareFile) { item in
                ActivityShareSheet(fileURL: item.url)
            }
            .fileExporter(
                isPresented: $showFileExporter,
                document: exportDocument,
                contentType: .ipaArchive,
                defaultFilename: exportFileName
            ) { result in
                if case .failure(let error) = result {
                    errorMessage = error.localizedDescription
                    showErrorAlert = true
                }
            }
            .alert("Đổi tên tệp .ipa", isPresented: $showRenameAlert) {
                TextField("Tên tệp mới (không cần .ipa)", text: $renameText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Hủy", role: .cancel) {}
                Button("Lưu") {
                    if let target = itemToRename {
                        do {
                            try storage.rename(target, newBaseName: renameText)
                        } catch {
                            errorMessage = error.localizedDescription
                            showErrorAlert = true
                        }
                    }
                }
            }
            .alert("Xóa toàn bộ kho IPA?", isPresented: $showDeleteAllConfirm) {
                Button("Hủy", role: .cancel) {}
                Button("Xóa tất cả", role: .destructive) {
                    storage.deleteAll()
                }
            } message: {
                Text("Hành động này sẽ xóa toàn bộ \(storage.items.count) tệp .ipa (\(storage.formattedTotalSize)) để giải phóng bộ nhớ máy.")
            }
            .alert("Thông báo", isPresented: $showErrorAlert) {
                Button("Đóng", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "Đã xảy ra lỗi.")
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "tray")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("Chưa có tệp .IPA nào")
                .font(.headline)
            Text("Các tệp .ipa sau khi chuyển đổi từ ZIP sẽ được lưu tại đây để bạn chia sẻ nhanh sang ESign, Feather, SideStore, LiveContainer hoặc lưu vào Tệp.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func itemRow(_ item: ExportedIPAItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "app.badge.checkmark.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.fileName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)

                    Text("\(item.formattedSize) • \(item.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()
            }

            HStack(spacing: 10) {
                Button {
                    shareFile = ShareableFile(url: item.fileURL)
                } label: {
                    Label("Ký / Chia sẻ", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundColor(.white)
                        .background(Capsule().fill(Color.green))
                }
                .buttonStyle(.plain)

                Button {
                    exportDocument = IPAExportDocument(sourceURL: item.fileURL)
                    exportFileName = item.fileURL.deletingPathExtension().lastPathComponent
                    showFileExporter = true
                } label: {
                    Label("Lưu Tệp", systemImage: "folder")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundColor(.accentColor)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                .buttonStyle(.plain)

                Button {
                    itemToRename = item
                    renameText = item.fileURL.deletingPathExtension().lastPathComponent
                    showRenameAlert = true
                } label: {
                    Label("Đổi tên", systemImage: "pencil")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundColor(.secondary)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}
