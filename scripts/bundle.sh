#!/usr/bin/env bash
# 把 SwiftPM 产物打包成 build/Daozai.app。
#
# 签名：优先用环境变量 DAOZAI_SIGN_IDENTITY，其次用本机自签名证书「Daozai Local Signing」（make signing-cert 生成），
# 都没有时临时签名。临时签名每次打包身份都会变，系统可能要求重新允许日历、完全磁盘访问等权限。
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
export MACOSX_DEPLOYMENT_TARGET=14.0
LOCAL_IDENTITY="Daozai Local Signing"

if [[ -f core/target/release/libdaozai_core.a ]]; then
  export DAOZAI_RUST=1
  echo "▸ 链接 Rust 核心"
else
  unset DAOZAI_RUST || true
  echo "▸ 未找到 Rust 核心（可选：make core），使用 Swift 实现"
fi

HAS_ADAPTER=1
./scripts/build-adapter.sh || { HAS_ADAPTER=0; echo "⚠︎ 播放器接口编译失败：打包继续，只支持「音乐」和 Spotify"; }

echo "▸ 编译岛仔（${CONFIG}）"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/Daozai.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/Daozai" "$APP/Contents/MacOS/Daozai"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# 表情序列图等 SwiftPM 资源包（Package.swift 的 .copy()），编译时放在二进制旁边，这里挪进应用包。
if [[ -d "$BIN_DIR/Daozai_Daozai.bundle" ]]; then
  cp -R "$BIN_DIR/Daozai_Daozai.bundle" "$APP/Contents/Resources/Daozai_Daozai.bundle"
else
  echo "⚠︎ 没找到 Daozai_Daozai.bundle（岛仔表情序列图），这个版本岛仔会退回矢量表情"
fi

# 发布用：把 GitHub 仓库写进应用，装了这个版本的人打开就能自动检查更新（签名前写，签名后不能再改）。
if [[ -n "${DAOZAI_UPDATE_REPO:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :DaozaiUpdateRepo ${DAOZAI_UPDATE_REPO}" "$APP/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :DaozaiUpdateRepo string ${DAOZAI_UPDATE_REPO}" "$APP/Contents/Info.plist"
  echo "▸ 更新仓库：${DAOZAI_UPDATE_REPO}"
fi

if [[ $HAS_ADAPTER == 1 ]]; then
  # 框架只给 /usr/bin/perl 加载，岛仔本身不链接它。ditto 保留框架里的符号链接。
  ditto build/adapter/MediaRemoteAdapter.framework "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
  cp build/adapter/mediaremote-adapter.pl "$APP/Contents/Resources/mediaremote-adapter.pl"
fi

# ---- 签名 ----
IDENTITY="${DAOZAI_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -v -p codesigning 2>/dev/null | grep "\"$LOCAL_IDENTITY\"" >/dev/null; then
  IDENTITY="$LOCAL_IDENTITY"
fi

sign_all() {
  local id="$1"
  if [[ $HAS_ADAPTER == 1 ]]; then
    codesign --force --sign "$id" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework" >/dev/null 2>&1 || return 1
  fi
  codesign --force --sign "$id" --entitlements Support/Daozai.entitlements "$APP" >/dev/null 2>&1 || return 1
}

if [[ -n "$IDENTITY" ]] && sign_all "$IDENTITY"; then
  echo "▸ 签名：${IDENTITY}（重新打包后系统权限不会丢）"
else
  [[ -n "$IDENTITY" ]] && echo "⚠︎ 用「${IDENTITY}」签名失败，改用临时签名"
  sign_all "-"
  echo "▸ 临时签名。每次重新打包后，日历、完全磁盘访问、钥匙串等权限可能要重新允许；运行一次 make signing-cert 可以避免。"
fi

codesign --verify --strict "$APP" 2>/dev/null || echo "⚠︎ 签名校验未通过，岛仔仍可在本机运行"
echo "✓ 已生成 $APP"
