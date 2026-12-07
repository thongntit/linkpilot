# LinkPilot

Ứng dụng menu bar cho macOS. LinkPilot nhận link từ các ứng dụng, tự mở theo quy tắc hoặc cho bạn chọn browser và profile.

## Cài đặt

LinkPilot hỗ trợ máy Mac Apple Silicon chạy macOS 14 trở lên.

```sh
brew install --cask thongntit/tap/linkpilot
```

Bạn cũng có thể tải `LinkPilot-macos-arm64.zip` và tệp checksum từ [GitHub Releases](https://github.com/thongntit/linkpilot/releases/latest). Giải nén ZIP và đưa `LinkPilot.app` vào Applications.

Bản phát hành được ký ad hoc. Nếu Gatekeeper chặn lần mở đầu, vào **System Settings → Privacy & Security → Open Anyway** để cho phép riêng LinkPilot.

## Thiết lập LinkPilot

Mở LinkPilot trong Applications.

1. Trong **LinkPilot Settings → General**, chọn **Set LinkPilot as Default…** và xác nhận trong macOS. Nếu cần, mở **Desktop & Dock Settings → Default web browser** và chọn **LinkPilot**.
2. Để tự mở mọi link chưa có quy tắc, chọn **Google Chrome · Default** ở mục **When no rule matches**. Chọn **Ask every time** để dùng picker.
3. Thêm quy tắc trong tab **Rules**, hoặc bật **Remember for this hostname** khi chọn đích trong picker. App áp dụng quy tắc khớp đầu tiên.

Trong **Rules → Add Rule…**, chọn **Path match** để lọc URL trong hostname đã nhập. **Exact path** khớp đúng pathname. **Path and subpaths** với `/work` khớp cả `/work` và `/work/docs`. Chọn **Any path** để áp dụng cho toàn bộ hostname. Nếu có cả quy tắc theo pathname và quy tắc chung cho cùng hostname, đặt quy tắc pathname ở trên.

Nếu macOS hạn chế đọc danh sách profile, Chrome Default vẫn dùng được. Để hiện thêm profile, bấm **Choose Chrome Profile Folder…** trong General. Hộp thoại mở ở `~/Library/Application Support/Google`. Chọn thư mục **Chrome** rồi bấm **Choose Chrome Folder**.

## Build từ mã nguồn

Cần macOS 14 trở lên và bộ công cụ Swift 6.0 trở lên.

```sh
swift test
./scripts/build-app.sh
open dist/LinkPilot.app
```

Workflow [macOS](https://github.com/thongntit/linkpilot/actions/workflows/macos.yml) chạy test và build cho pull request. Mỗi lần build thành công trên `main` sẽ có một GitHub Release kèm ZIP và checksum SHA-256. Homebrew đồng bộ bản mới từ GitHub Releases.

[Đặc tả sản phẩm và kỹ thuật](SPEC.md) · [Bằng chứng khảo sát](RESEARCH.md)
