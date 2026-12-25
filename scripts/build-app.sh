#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product AlbaStudio
BIN="$(swift build -c "$CONFIG" --show-bin-path)/AlbaStudio"
APP="${2:-build/Alba Studio.app}"
rm -rf "$APP" build/icon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AlbaStudio"
swift scripts/icon.swift build/icon.iconset
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/icon.iconset
xcrun actool scripts/Assets.xcassets --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 --accent-color AccentColor --output-partial-info-plist build/accent.plist > /dev/null
rm -f build/accent.plist
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.albastudio.app</string>
<key>CFBundleName</key><string>Alba Studio</string>
<key>CFBundleDisplayName</key><string>Alba Studio</string>
<key>CFBundleExecutable</key><string>AlbaStudio</string>
<key>NSAccentColorName</key><string>AccentColor</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>vi</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Image</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>None</string><key>LSItemContentTypes</key><array><string>public.image</string><string>public.folder</string></array></dict></array>
<key>NSHighResolutionCapable</key><true/>
<key>NSPhotoLibraryUsageDescription</key><string>Choose photos from your library to edit in Alba Studio.</string>
<key>NSCameraUsageDescription</key><string>Receive photos from a camera connected over USB.</string>
</dict></plist>
P
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/vi.lproj"
cat > "$APP/Contents/Resources/vi.lproj/InfoPlist.strings" <<'P'
NSPhotoLibraryUsageDescription = "Để chọn ảnh từ thư viện và chỉnh trong Alba Studio.";
NSCameraUsageDescription = "Để nhận ảnh từ máy ảnh cắm qua USB.";
P
cat > "$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'P'
NSPhotoLibraryUsageDescription = "Choose photos from your library to edit in Alba Studio.";
NSCameraUsageDescription = "Receive photos from a camera connected over USB.";
P
codesign --force --sign - "$APP"
echo "${APP:a}"
