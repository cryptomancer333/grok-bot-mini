#!/bin/bash
# Build Grok Bot Mini.app with Xcode Command Line Tools only.
# Uses swiftc (via xcrun). Does not call xcodebuild and does not need a full Xcode install.
# -swift-version 5 keeps the Swift 6.4 compiler in Swift 5 language mode, which
# Command Line Tools accept. The sources also avoid the Swift 6 C-global and
# Sendable-callback errors (Accessibility prompt key, Carbon handler, workspace hops).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Grok Bot Mini"
EXEC="GrokBotMini"
OUT="$ROOT/release-app"
APP="$OUT/$APP_NAME.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
MASCOT="$ROOT/assets/grok-bot-mascot.jpg"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "build.sh has to run on macOS. Xcode Command Line Tools provide swiftc, sips, iconutil, and codesign." >&2
  exit 1
fi

if [[ ! -f "$MASCOT" ]]; then
  echo "Missing $MASCOT" >&2
  exit 1
fi

SDK="$(xcrun --sdk macosx --show-sdk-path)"
SWIFTC="$(xcrun -f swiftc)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$OUT"
rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

SOURCES=(
  "$ROOT/Sources/AppMain.swift"
  "$ROOT/Sources/Hotkey.swift"
  "$ROOT/Sources/Panel.swift"
  "$ROOT/Sources/Handoff.swift"
  "$ROOT/Sources/CornerMascot.swift"
)

compile_arch() {
  local arch="$1"
  local output="$2"
  "$SWIFTC" -O -parse-as-library -swift-version 5 \
    -sdk "$SDK" \
    -target "${arch}-apple-macosx14.0" \
    -framework AppKit \
    -framework Carbon \
    -framework ApplicationServices \
    -framework ServiceManagement \
    -o "$output" \
    "${SOURCES[@]}"
}

host="$(uname -m)"
compile_arch "$host" "$TMP/hostbin"
cp "$TMP/hostbin" "$MACOS/$EXEC"

other="x86_64"
if [[ "$host" == "x86_64" ]]; then other="arm64"; fi
if compile_arch "$other" "$TMP/otherbin"; then
  lipo -create "$TMP/hostbin" "$TMP/otherbin" -output "$MACOS/$EXEC"
  echo "Universal binary: arm64 and x86_64"
else
  echo "Built for ${host} only. The ${other} slice did not compile."
fi
chmod +x "$MACOS/$EXEC"

# Center-crop the mascot so the figure fills a rounded-square icon.
# sips -c crops from the center. The system mask rounds the corners, so the
# artwork stays square here.
width="$(sips -g pixelWidth "$MASCOT" | awk '/pixelWidth/ { print $2 }')"
height="$(sips -g pixelHeight "$MASCOT" | awk '/pixelHeight/ { print $2 }')"
side="$width"
if (( height < side )); then side="$height"; fi
side=$(( side * 78 / 100 ))
if (( side % 2 )); then side=$(( side - 1 )); fi
if (( side < 16 )); then
  echo "Mascot image is too small to crop." >&2
  exit 1
fi
sips -s format png -c "$side" "$side" "$MASCOT" --out "$TMP/cropped.png" >/dev/null

iconset="$TMP/AppIcon.iconset"
mkdir -p "$iconset"
# size, filename. @2x files are named for the point size and stored at twice the pixels.
while read -r px name; do
  sips -z "$px" "$px" "$TMP/cropped.png" --out "$iconset/$name" >/dev/null
done <<'EOF'
16 icon_16x16.png
32 icon_16x16@2x.png
32 icon_32x32.png
64 icon_32x32@2x.png
128 icon_128x128.png
256 icon_128x128@2x.png
256 icon_256x256.png
512 icon_256x256@2x.png
512 icon_512x512.png
1024 icon_512x512@2x.png
EOF
iconutil -c icns "$iconset" -o "$RESOURCES/AppIcon.icns"

cp "$ROOT/Info.plist" "$CONTENTS/Info.plist"
cp "$MASCOT" "$RESOURCES/Mascot.jpg"
cp "$ROOT/assets/MenuBarIcon.pdf" "$RESOURCES/MenuBarIcon.pdf"
cp "$ROOT/assets/MenuBarIcon.png" "$RESOURCES/MenuBarIcon.png"
cp "$ROOT/assets/MenuBarIcon2x.png" "$RESOURCES/MenuBarIcon2x.png"
cp "$ROOT/assets/grok-mascot-8bit.png" "$RESOURCES/CornerSprite.png"
printf 'APPL????' > "$CONTENTS/PkgInfo"

codesign -s - --force "$APP"
echo "Built $APP"
