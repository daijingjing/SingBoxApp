#!/usr/bin/env bash
set -euo pipefail

# 构建 SingBox.app（菜单栏应用）。需要 macOS 14+ 与 Swift 工具链。
# 用法：
#   ./build.sh              # 构建到 build/SingBox.app
#   ./build.sh --install    # 构建并复制到 /Applications

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
APP_NAME="SingBox"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "==> 编译 (${CONFIG})"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "==> 生成 App Bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/SingBoxApp" "$APP/Contents/MacOS/SingBox"
cp "$BIN_DIR/singbox-helper" "$APP/Contents/MacOS/singbox-helper"
chmod 755 "$APP/Contents/MacOS/SingBox" "$APP/Contents/MacOS/singbox-helper"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>SingBox</string>
    <key>CFBundleIdentifier</key>
    <string>com.singbox.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SingBox</string>
    <key>CFBundleDisplayName</key>
    <string>Sing-Box</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
PLIST

# 可选：生成图标
if [ -f "$ROOT/Tools/make_icon.swift" ] && command -v iconutil >/dev/null 2>&1; then
  echo "==> 生成图标"
  if swift "$ROOT/Tools/make_icon.swift" "$BUILD_DIR/AppIcon.icns" >/dev/null 2>&1; then
    cp "$BUILD_DIR/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
  else
    echo "    （图标生成失败，跳过）"
  fi
fi

echo "==> 签名（ad-hoc）"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "    （签名失败，未签名也能本机运行）"

echo "==> 完成: $APP"

if [ "${1:-}" = "--install" ]; then
  echo "==> 复制到 /Applications"
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  echo "已安装: /Applications/$APP_NAME.app"
  echo "提示：首次运行后，在菜单栏面板里点“安装后台服务”，输入一次管理员密码即可。"
fi
