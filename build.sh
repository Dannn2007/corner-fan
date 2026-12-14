#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; cd "$ROOT"
APP_NAME="CornerFan"; CONFIG="${1:-release}"; APP_DIR="$ROOT/dist/$APP_NAME.app"
SWIFT_FLAGS="${SWIFT_FLAGS:-}"

# 优先用 SwiftPM；但新版 Command Line Tools 不再带 Platforms/ 目录，
# `swift build` 会以 "unable to lookup item 'PlatformPath'" 失败。
# 这时退回 swiftc 直接编译（工程没有外部依赖，等价）。
build_with_swiftpm() {
  swift build -c "$CONFIG" $SWIFT_FLAGS
  BIN_PATH="$(swift build -c "$CONFIG" $SWIFT_FLAGS --show-bin-path)"
  cp "$BIN_PATH/$APP_NAME" "$ROOT/.build/$APP_NAME.bin"
}

if ! build_with_swiftpm >/dev/null 2>"$ROOT/.build-error.log"; then
  echo "swift build 不可用，退回 swiftc 直接编译（原因见 .build-error.log）"
  SDK="$(xcrun --show-sdk-path)"
  ARCH="$(uname -m)"
  mkdir -p "$ROOT/.build"
  swiftc -O -sdk "$SDK" -target "${ARCH}-apple-macos13.0" \
    "$ROOT"/Sources/"$APP_NAME"/*.swift -o "$ROOT/.build/$APP_NAME.bin"
fi

rm -rf "$APP_DIR"; mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$ROOT/.build/$APP_NAME.bin" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT/Resources/corner-fan-app.html" "$APP_DIR/Contents/Resources/corner-fan-app.html"
codesign --force --sign - --timestamp=none "$APP_DIR" >/dev/null 2>&1 || true
echo "Built: $APP_DIR"
