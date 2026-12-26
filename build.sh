#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
src="$PWD"
out="$src/build/G HUB 修复.app"
cache="${TMPDIR:-/private/tmp}/repair-ghub-cache"
tmp=$(mktemp -d)
cd "$tmp"
mkdir -p Icon.iconset "$out/Contents/MacOS" "$out/Contents/Resources"
swift -module-cache-path "$cache" "$src/icon.swift"
iconutil -c icns Icon.iconset -o "$out/Contents/Resources/Icon.icns"
swiftc -O -whole-module-optimization -module-cache-path "$cache" "$src"/Sources/*.swift "$src/main.swift" -o "$tmp/GHubRepair"
cp "$tmp/GHubRepair" "$out/Contents/MacOS/GHubRepair"
cat > "$out/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GHubRepair</string>
<key>CFBundleIdentifier</key><string>org.qiushan.GHubRepair</string>
<key>CFBundleName</key><string>G HUB 修复</string>
<key>CFBundleDisplayName</key><string>G HUB 修复</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>Icon</string>
<key>CFBundleVersion</key><string>3</string>
<key>CFBundleShortVersionString</key><string>2.1</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAccessibilityUsageDescription</key><string>在你选择接管后，将 G502 X 的侧键转换为复制、粘贴等快捷键。不会读取剪贴板。</string>
</dict></plist>
PLIST
plutil -lint "$out/Contents/Info.plist"
codesign --force --sign - "$out"
codesign --verify --strict "$out"
