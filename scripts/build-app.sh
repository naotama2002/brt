#!/bin/bash
# BrowserRouter.app を作る。
#
#   ./scripts/build-app.sh              # リリースビルド → build/BrowserRouter.app
#   SIGN_IDENTITY="BrowserRouter Dev" ./scripts/build-app.sh
#   INSTALL=1 ./scripts/build-app.sh    # ~/Applications にも入れる
#
# 署名について:
#   既定は「アドホック署名」（SIGN_IDENTITY="-"）。このアプリは基本的に特別な許可を使いませんが、
#   ウィンドウ名での振り分け（アクセシビリティ）を使う場合は、自己署名の証明書で署名すると
#   作り直しても許可が引き継がれます。手順は README.md を参照。
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

./scripts/check-no-network.sh
./scripts/embed-runtime.sh --check

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf build/BrowserRouter.app
mkdir -p build/BrowserRouter.app/Contents/MacOS build/BrowserRouter.app/Contents/Resources
cp "$BIN_DIR/BrowserRouter" build/BrowserRouter.app/Contents/MacOS/BrowserRouter
cp Resources/Info.plist build/BrowserRouter.app/Contents/Info.plist

codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" build/BrowserRouter.app
codesign --verify --verbose=2 build/BrowserRouter.app

echo "できました: build/BrowserRouter.app"

if [[ "${INSTALL:-0}" == "1" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x BrowserRouter 2>/dev/null || true
  rm -rf "$HOME/Applications/BrowserRouter.app"
  cp -R build/BrowserRouter.app "$HOME/Applications/BrowserRouter.app"
  echo "インストールしました: ~/Applications/BrowserRouter.app"
  # Launch Services に場所を知らせる（既定のブラウザの候補に出すため）
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/BrowserRouter.app" || true
  open "$HOME/Applications/BrowserRouter.app"
fi
