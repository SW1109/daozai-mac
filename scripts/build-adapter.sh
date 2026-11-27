#!/usr/bin/env bash
# 编译 MediaRemoteAdapter.framework（读取任意播放器的「正在播放」）。
#
# 不用 CMake：直接调用系统自带的 clang，只装 Command Line Tools 也能编译。
# 产物：build/adapter/MediaRemoteAdapter.framework 与 build/adapter/mediaremote-adapter.pl
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="vendor/mediaremote-adapter"
OUT="build/adapter"
FW="$OUT/MediaRemoteAdapter.framework"
BIN="$FW/Versions/A/MediaRemoteAdapter"
ARCHS="${ARCHS:-arm64 x86_64}"

# 源码没变就跳过。
if [[ -f "$BIN" && -f "$OUT/mediaremote-adapter.pl" && -z "$(find "$SRC" scripts/build-adapter.sh -newer "$BIN" -type f -print -quit)" ]]; then
  echo "▸ 播放器接口已是最新"
  exit 0
fi

echo "▸ 编译播放器接口（MediaRemoteAdapter）"
rm -rf "$FW"
mkdir -p "$FW/Versions/A/Resources"

ARCH_FLAGS=()
for arch in $ARCHS; do ARCH_FLAGS+=(-arch "$arch"); done

clang -dynamiclib \
  ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} \
  -mmacosx-version-min=14.0 \
  -fobjc-arc -fvisibility=default -O2 -w \
  -I"$SRC/include" -I"$SRC/src" \
  "$SRC"/src/adapter/*.m "$SRC"/src/private/MediaRemote.m "$SRC"/src/utility/*.m \
  -framework Foundation -framework AppKit -framework CoreServices \
  -framework ImageIO -framework UniformTypeIdentifiers \
  -install_name "@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" \
  -o "$BIN"

cat > "$FW/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>MediaRemoteAdapter</string>
	<key>CFBundleIdentifier</key>
	<string>com.vandenbe.MediaRemoteAdapter</string>
	<key>CFBundleName</key>
	<string>MediaRemoteAdapter</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>0.1</string>
	<key>CFBundleVersion</key>
	<string>0.1.0</string>
</dict>
</plist>
PLIST

ln -sfn A "$FW/Versions/Current"
ln -sfn Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
ln -sfn Versions/Current/Resources "$FW/Resources"
codesign --force --sign - "$FW" >/dev/null

cp "$SRC/bin/mediaremote-adapter.pl" "$OUT/mediaremote-adapter.pl"
echo "✓ $FW"
