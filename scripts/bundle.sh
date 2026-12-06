#!/usr/bin/env bash
# aun.app を作る:  ./scripts/bundle.sh [--install] [--no-voice]
#   build/aun.app  (--install なら ~/Applications にも置く)
#   --no-voice: VOICEVOX Core を入れない（初回セットアップの動作確認用。配布の形に近い）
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

# VOICEVOX Core（C API 直結で WhiteCUL を合成する）。ライセンス・利用規約の文書も一緒に入れる（クレジット表記が条件）。
V=models/voicevox_core
if [[ " $* " == *" --no-voice "* ]]; then
  echo "--no-voice: VOICEVOX Core は入れません" >&2
elif [[ -f $V/c_api/lib/libvoicevox_core.dylib ]]; then
  R="$APP/Contents/Resources/voicevox_core"
  mkdir -p "$R/c_api" "$R/onnxruntime" "$R/models/vvms"
  rsync -a "$V/c_api/lib" "$V/c_api/LICENSE" "$V/c_api/README.txt" "$V/c_api/VERSION" "$R/c_api/"
  rsync -a "$V/onnxruntime/" "$R/onnxruntime/"
  rsync -a "$V/dict" "$R/"
  cp "$V/models/TERMS.txt" "$V/models/README.txt" "$R/models/"
  for f in "$V"/models/vvms/*.vvm; do        # WhiteCUL を含む声のモデルを 1 つだけ入れる
    if unzip -p "$f" metas.json 2>/dev/null | grep -q WhiteCUL; then cp "$f" "$R/models/vvms/"; break; fi   # VoicevoxNative も、最初に見つかった 1 つを読む
  done
else
  echo "models/voicevox_core がないので、VOICEVOX Core は入れません（TTS サーバーが要ります）" >&2
fi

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
  <key>NSCalendarsFullAccessUsageDescription</key><string>今日・明日の予定と、次の予定を読み上げるために、カレンダーを読みます。予定は端末の外に出しません。</string>
  <key>NSCalendarsUsageDescription</key><string>今日・明日の予定と、次の予定を読み上げるために、カレンダーを読みます。予定は端末の外に出しません。</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>話しかけた声を文字にするために、音声認識を使います（端末内で処理します）。</string>
</dict></plist>
PLIST

# 署名: 同じ証明書で署名すると、ビルドし直してもマイク・カレンダーの許可が引き継がれる（アドホック署名はビルドごとに別のアプリ扱い）。
# 証明書は scripts/make_signing_cert.sh で 1 回だけ作る。なければアドホック署名にする。
IDENTITY="aun local signing"
if security find-identity -p codesigning | grep -q "$IDENTITY"; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "注意: 署名用の証明書がないので、アドホック署名にします（ビルドのたびに許可を求められます）。scripts/make_signing_cert.sh で作れます。"
  codesign --force --sign - "$APP"
fi
echo "built: $APP ($(du -sh "$APP" | cut -f1))"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  rm -rf ~/Applications/aun.app
  cp -R "$APP" ~/Applications/aun.app
  echo "installed: ~/Applications/aun.app"
fi
