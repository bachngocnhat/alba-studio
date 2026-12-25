# Alba Studio

App Mac chụp nối dây, chỉnh ảnh RAW theo preset và trình chiếu ra màn hình ngoài.

## Mở app

`build/Alba Studio.app`

Build lại: `./scripts/build-app.sh` (cần Xcode). Chạy test: `swift test`.

## Nối Sony ZV-E10

1. Trên máy: Menu → Mạng/USB → Chế độ kết nối USB → PC Remote.
2. Nếu có mục nơi lưu ảnh của PC Remote, chọn lưu cả máy ảnh và máy tính.
3. Cắm dây USB truyền được dữ liệu, mở app, bấm chụp trên máy hoặc ⌘T.

Phần USB mới được thử với máy ảnh giả lập, chưa thử với máy thật.

## Dữ liệu

- Phiên chụp: `~/Pictures/Alba Studio/<tên phiên>`; ảnh gốc ở `Originals`, ảnh xuất ở `Exports`.
- Preset và khung: `~/Library/Application Support/Alba Studio`.
- Ảnh thêm từ thư mục được dùng tại chỗ, không chép vào phiên. App không sửa file gốc.

## Mã nguồn

- `Sources/AlbaCore`: xử lý ảnh, preset, giao tiếp Sony, xuất ảnh.
- `Sources/AlbaStudio`: giao diện, kết nối USB, màn hình ngoài.
