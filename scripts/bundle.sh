#!/usr/bin/env bash
# aun.app を作る:  ./scripts/bundle.sh [--install]
#   build/aun.app  (--install なら ~/Applications にも置く)
# 立ち絵（assets/whitecul）はアプリの中にコピーする。リポジトリには入れない（ADR-0003）。
# マイクの許可を、ターミナルではなく aun.app に付けるための .app。署名は ad-hoc。
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -f assets/whitecul/manifest.json ]] || { echo "assets/whitecul がありません。scripts/psd_export.py で書き出してください" >&2; exit 1; }

swift build -c release > build.log 2>&1 || { cat build.log >&2; exit 1; }
rm -f build.log

APP="build/aun.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/aun-app "$APP/Contents/MacOS/aun-app"
rsync -a assets/whitecul/ "$APP/Contents/Resources/whitecul/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.aun.app</string>
  <key>CFBundleName</key><string>aun</string>
  <key>CFBundleDisplayName</key><string>aun</string>
  <key>CFBundleExecutable</key><string>aun-app</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>話しかけた声を聞き取るために、マイクを使います。音声は端末の外に出しません。</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>話しかけた声を文字にするために、音声認識を使います（端末内で処理します）。</string>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
echo "built: $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/aun.app
  cp -R "$APP" ~/Applications/aun.app
  echo "installed: ~/Applications/aun.app"
fi
