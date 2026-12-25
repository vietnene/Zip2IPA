# Zip2IPA (iOS)

Ứng dụng iOS (SwiftUI, iOS 16+) chuyển đổi tệp `.zip` sang `.ipa` chuẩn ngay trên iPhone để ký cài đặt nhanh qua **ESign, Feather, Scarlet, GBox, AltStore, SideStore, LiveContainer / LC Sign, TrollStore**.

## Luồng 2 chạm tối ưu thời gian (Share Sheet)
1. Tải tệp `.zip` trên Safari, Telegram, Zalo, Google Drive hoặc ứng dụng Tệp (Files).
2. Bấm **Chia sẻ (Share)** → chọn **Zip2IPA** ngay trên hàng ứng dụng.
3. App tự động chuyển sang `.ipa` (giữ nguyên tên tệp gốc như `v3`, `v4`, `SONIC_NoKey_v3` trong chưa tới 1 giây với chế độ Fast Convert) và **tự mở ngay bảng Chia sẻ** chứa tệp `.ipa` để bạn bấm gửi thẳng sang **ESign / Feather / SideStore / LiveContainer / TrollStore** ký luôn.

> **Mẹo trên iPhone:** Lần đầu bấm Share một tệp `.zip`, vuốt thanh biểu tượng ứng dụng sang phải → bấm **Thêm (...)** → **Sửa** → ghim **Zip2IPA** lên đầu danh sách Yêu thích để lần sau chỉ cần 1 chạm.

## Tính năng chính
- **Xuất hiện trực tiếp trong mục Chia sẻ iOS (`CFBundleDocumentTypes`):** Không dùng `ShareExtension.appex` nên không tốn App ID phụ, không lỗi App Group khi ký lại bằng chứng chỉ cá nhân / P12 / Apple ID Free / LC Sign.
- **Giữ nguyên tên tệp `.zip` gốc:** Ví dụ `SONIC_NoKey_v3.zip` → `SONIC_NoKey_v3.ipa`, kèm nút chọn nhanh sang tên từ `Info.plist` nếu cần.
- **Chuyển đổi hàng loạt (Batch Convert):** Chọn nhiều tệp `.zip` cùng lúc trong ứng dụng Tệp để xuất toàn bộ sang `.ipa` trong 1 lượt.
- **Cảnh báo thông minh Bundle ID hệ thống (`com.apple.*`):** Tự phát hiện Bundle ID bắt đầu bằng `com.apple.` và cung cấp nút đổi nhanh sang Bundle ID an toàn chỉ bằng 1 chạm.
- **Chuẩn hóa mọi loại ZIP & hỗ trợ ký:**
  - Tự nhận diện `Payload/*.app`, `Folder/Payload/*.app`, `*.app` trực tiếp và ZIP bọc file `.ipa` (GitHub Actions artifact).
  - Xóa chữ ký cũ (`_CodeSignature`, `embedded.mobileprovision`, `SC_Info`).
  - Tự khôi phục quyền thực thi `0755` cho file binary chính và `Frameworks`.
  - Tùy chọn xóa `PlugIns` / `Watch` / `Extensions`, sửa Tên App / Bundle ID (`+ .clone`) / Version, bật `UIFileSharingEnabled`.

## Cách build file `.ipa` bằng GitHub Actions (từ máy Windows)
1. Đẩy toàn bộ thư mục `Zip2IPA` lên một repository GitHub mới (nhánh `main`).
2. Vào tab **Actions** → chọn workflow **Build Unsigned IPA (Zip2IPA)** → chờ hoàn tất (~2–3 phút).
3. Tải artifact **Zip2IPA-IPA** → giải nén lấy `Zip2IPA-unsigned.ipa` và ký cài lên iPhone.
