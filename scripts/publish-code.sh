#!/usr/bin/env bash
# 第一次把代码推到 GitHub：make publish-code REPO=你的用户名/daozai-mac
#
# 事先在 https://github.com/new 建一个空仓库（不要勾选添加 README、.gitignore、License）。
# 推送时如果问用户名和密码：用户名填 GitHub 用户名，密码填 Personal access token
# （https://github.com/settings/tokens → Generate new token (classic) → 勾选 repo），不是登录密码。
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="${REPO:-}"
if ! printf '%s' "$REPO" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
  echo "✗ 请指定仓库：make publish-code REPO=你的用户名/daozai-mac"
  exit 1
fi
URL="https://github.com/${REPO}.git"

# 岛仔所在的目录可能本身在另一个 git 仓库里：这里单独建一个仓库，只包含岛仔。
if [[ ! -d .git ]]; then
  echo "▸ 在 $(pwd) 新建 git 仓库"
  git init -q -b main
fi

if git remote get-url origin >/dev/null 2>&1; then
  if [[ "$(git remote get-url origin)" != "$URL" ]]; then
    echo "▸ origin 改为 ${URL}"
    git remote set-url origin "$URL"
  fi
else
  git remote add origin "$URL"
fi

# 提交需要名字和邮箱。没设置过的话问一下，只记在这个仓库里。
if [[ -z "$(git config user.email || true)" ]]; then
  echo "git 还没有设置提交者信息（会公开显示在 GitHub 提交记录里）。"
  printf '名字（比如 GitHub 用户名）：'; read -r NAME
  echo "邮箱：不想公开真实邮箱的话，可以用 GitHub 提供的隐私邮箱，"
  echo "      在 https://github.com/settings/emails 里能看到，形如 12345678+用户名@users.noreply.github.com"
  printf '邮箱：'; read -r EMAIL
  git config user.name "$NAME"
  git config user.email "$EMAIL"
fi

git add -A
if git diff --cached --quiet; then
  echo "▸ 没有新的改动"
else
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
  git commit -q -m "岛仔 macOS 版 ${VERSION}"
  echo "▸ 已提交：岛仔 macOS 版 ${VERSION}"
fi

echo "▸ 推送到 ${URL}"
git push -u origin main
echo "✓ 代码已推送：https://github.com/${REPO}"
echo "  下一步：make release REPO=${REPO}"
