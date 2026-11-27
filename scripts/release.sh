#!/usr/bin/env bash
# 打包发布：生成安装包（.dmg）、自动更新用的 .zip、校验文件和发布说明，都放在 build/release/。
#
#   make release REPO=你的用户名/daozai-mac          生成安装包
#   make release REPO=... PUBLISH=1                  再用 gh 命令直接发布（需要另外安装 gh 并 gh auth login）
#   SKIP_TEST=1 make release ...                      跳过自检
#
# REPO 不填时从 git 的 origin 地址里取。仓库会写进应用，装了这个版本的人能自动检查更新。
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
ARCH="$(uname -m)"

# ---- 仓库 ----
REPO="${REPO:-}"
if [[ -z "$REPO" ]] && git rev-parse --git-dir >/dev/null 2>&1; then
  URL="$(git remote get-url origin 2>/dev/null || true)"
  # https://github.com/owner/repo(.git) 或 git@github.com:owner/repo(.git)
  REPO="$(printf '%s' "$URL" | sed -E 's#^(https://github\.com/|git@github\.com:)##; s#\.git$##')"
  [[ "$REPO" == "$URL" ]] && REPO=""
fi
if [[ -z "$REPO" ]]; then
  echo "✗ 请指定 GitHub 仓库：make release REPO=你的用户名/daozai-mac"
  exit 1
fi
if ! printf '%s' "$REPO" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
  echo "✗ 仓库格式不对：${REPO}（应该是 用户名/仓库名）"
  exit 1
fi

# ---- 发布说明必须先写好 ----
NOTES_SRC="CHANGELOG.md"
if ! grep -q "^## ${VERSION}" "$NOTES_SRC" 2>/dev/null; then
  echo "✗ CHANGELOG.md 里还没有「## ${VERSION}」这一节，先写好这个版本的更新内容"
  exit 1
fi

# ---- 自检 ----
if [[ "${SKIP_TEST:-0}" != "1" ]]; then
  echo "▸ 自检（跳过：SKIP_TEST=1）"
  if ! make selftest; then
    echo "✗ 自检没通过，已停止发布。确认只是网络原因（比如在线查词超时）的话，可以 SKIP_TEST=1 重试"
    exit 1
  fi
fi

# ---- 打包 ----
DAOZAI_UPDATE_REPO="$REPO" ./scripts/bundle.sh
APP="build/Daozai.app"

SIGNED_WITH_CERT=1
if ! codesign -dvv "$APP" 2>&1 | grep "^Authority=" >/dev/null; then
  SIGNED_WITH_CERT=0
  echo ""
  echo "⚠︎ 这次是临时签名（没有证书）。别人装上后，自动更新无法核对来源，会拒绝安装新版本。"
  echo "  建议先 make signing-cert，再重新 make release。确定要继续发布请输入 yes："
  read -r answer
  [[ "$answer" == "yes" ]] || exit 1
fi

OUT="build/release"
rm -rf "$OUT"
mkdir -p "$OUT"
BASE="Daozai-${VERSION}-macOS-${ARCH}"

echo "▸ 生成 ${BASE}.zip（自动更新用）"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/${BASE}.zip"

echo "▸ 生成 ${BASE}.dmg（安装包）"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Daozai.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/打不开时看这里.txt" <<'EOF'
岛仔没有经过 Apple 公证，第一次打开时系统会拦一下，这是正常的：

1. 把「Daozai」拖进「Applications（应用程序）」文件夹。
2. 双击打开，系统提示「无法验证开发者」或「Apple 无法检查是否包含恶意软件」时，点「完成」。
3. 打开「系统设置 → 隐私与安全性」，拉到最下面，在「已阻止打开 Daozai」旁边点「仍要打开」，输入登录密码。
4. 之后就能正常打开了。

也可以在「终端」里运行这一行，效果一样：
    xattr -dr com.apple.quarantine /Applications/Daozai.app

岛仔只支持 macOS 14 及以上。
EOF
hdiutil create -volname "岛仔 ${VERSION}" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$OUT/${BASE}.dmg" >/dev/null
if [[ $SIGNED_WITH_CERT == 1 ]]; then
  IDENTITY="${DAOZAI_SIGN_IDENTITY:-Daozai Local Signing}"
  codesign --force --sign "$IDENTITY" "$OUT/${BASE}.dmg" >/dev/null 2>&1 || true
fi

( cd "$OUT" && shasum -a 256 "${BASE}.dmg" "${BASE}.zip" > SHA256SUMS.txt )

# 发布说明：CHANGELOG 里这个版本的一节 + 安装说明
awk -v v="## ${VERSION}" 'index($0, v) == 1 { on = 1; next } /^## / && on { exit } on' "$NOTES_SRC" > "$OUT/notes.md"
cat >> "$OUT/notes.md" <<EOF

---

**下载**：普通安装选 \`${BASE}.dmg\`，打开后把岛仔拖进「应用程序」。\`.zip\` 是给应用内自动更新用的，也可以直接解压使用。

**第一次打开**：岛仔没有经过 Apple 公证，系统会拦一下。点「完成」后到「系统设置 → 隐私与安全性」最下面点「仍要打开」即可；或在终端运行 \`xattr -dr com.apple.quarantine /Applications/Daozai.app\`。

**系统要求**：macOS 14 及以上，Apple 芯片（${ARCH}）。

**校验**：\`shasum -a 256 -c SHA256SUMS.txt\`
EOF

echo ""
echo "✓ 已生成 ${OUT}/"
ls -lh "$OUT" | awk 'NR>1 { print "    " $5 "  " $9 }'

if [[ "${PUBLISH:-0}" == "1" ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "✗ 没有找到 gh 命令。可以按下面的「手动发布」操作。"
    PUBLISH=0
  else
    gh release create "v${VERSION}" "$OUT/${BASE}.dmg" "$OUT/${BASE}.zip" "$OUT/SHA256SUMS.txt" \
      --repo "$REPO" --title "岛仔 ${VERSION}" --notes-file "$OUT/notes.md"
    echo "✓ 已发布：https://github.com/${REPO}/releases/tag/v${VERSION}"
    exit 0
  fi
fi

cat <<EOF

手动发布（网页上传）：
  1. 先把代码推到 GitHub（第一次：make publish-code REPO=${REPO}；之后：git push）。
  2. 打开 https://github.com/${REPO}/releases/new
  3. 「Choose a tag」里输入 v${VERSION}，选「Create new tag」。
  4. 标题填：岛仔 ${VERSION}
  5. 说明：把 ${OUT}/notes.md 的内容粘进去（已帮你复制到剪贴板）。
  6. 把 ${OUT} 里的 .dmg、.zip、SHA256SUMS.txt 三个文件拖进附件区，点「Publish release」。
EOF
pbcopy < "$OUT/notes.md" 2>/dev/null || true
open "$OUT" 2>/dev/null || true
