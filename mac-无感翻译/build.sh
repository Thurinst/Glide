#!/bin/bash
# 在 Mac 上编译 无感翻译.app（需要 Xcode Command Line Tools：xcode-select --install）
# 用法：cd 到本目录，./build.sh ，产物在 ./无感翻译.app ，拖进 /Applications 即可
set -e
cd "$(dirname "$0")"
# 目标系统定为 macOS 15：截图已改用 ScreenCaptureKit（SCScreenshotManager，macOS 14+ 才有），
# 旧的 CGWindowListCreateImage 在 macOS 15.0 被废弃、新版 SDK 里直接不可用，定到 14 反而编不过。
export MACOSX_DEPLOYMENT_TARGET=15.0
APP="无感翻译.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift 源码…"
swiftc -O \
  -o "$APP/Contents/MacOS/无感翻译" \
  TranslateApp/main.swift \
  TranslateApp/TranslationService.swift \
  TranslateApp/SelectionMonitor.swift \
  TranslateApp/PopupWindow.swift \
  TranslateApp/SpeechService.swift \
  TranslateApp/SettingsView.swift \
  TranslateApp/HistoryStore.swift \
  TranslateApp/HotkeyManager.swift \
  TranslateApp/InteractionSafety.swift \
  TranslateApp/PopButton.swift \
  TranslateApp/ScreenshotOCR.swift \
  TranslateApp/DesignSystem.swift \
  TranslateApp/MainWindow.swift \
  TranslateApp/StatisticsWindow.swift \
  TranslateApp/MemoryPanelWindow.swift \
  TranslateApp/DeleteGuardUI.swift \
  TranslateApp/SoulIdentityViews.swift \
  TranslateApp/Updater.swift \
  TranslateApp/Data/Database.swift \
  TranslateApp/Data/Schema.swift \
  TranslateApp/Data/Repositories.swift \
  TranslateApp/Data/EventCollector.swift \
  TranslateApp/Data/DataLayer.swift \
  TranslateApp/Data/StatisticsService.swift \
  TranslateApp/Data/MemoryService.swift \
  TranslateApp/Data/MemoryMarkdown.swift \
  TranslateApp/Data/MemoryInjection.swift \
  TranslateApp/Data/UILogic.swift \
  TranslateApp/Data/KeychainStore.swift \
  -lsqlite3 \
  -framework AppKit -framework AVFoundation -framework Vision -framework ServiceManagement -framework ScreenCaptureKit -framework CoreVideo -framework Security

cp Info.plist "$APP/Contents/Info.plist"
# App 图标：由 iconset 生成 icns 放进 Resources（Info.plist CFBundleIconFile=AppIcon）
if [ ! -d AppIcon.iconset ] && [ -d IconB64 ]; then
  mkdir -p AppIcon.iconset
  for f in IconB64/*.b64; do
    base64 -D -i "$f" -o "AppIcon.iconset/$(basename "$f" .b64)" 2>/dev/null || base64 -d "$f" > "AppIcon.iconset/$(basename "$f" .b64)"
  done
fi
if [ -d AppIcon.iconset ]; then
  iconutil -c icns AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns" || true
fi
echo "==> 完成：$APP"
echo "首次运行：右键 -> 打开（绕过未签名提示），再去 系统设置 -> 隐私与安全性 -> 辅助功能 勾选本 App。"
open "$APP" 2>/dev/null || true
