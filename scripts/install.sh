#!/usr/bin/env bash
# 打包并安装到「应用程序」，替换正在运行的旧版本，然后启动。
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/bundle.sh

DEST="/Applications"
if [[ ! -w "$DEST" ]]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi

# 退出正在运行的岛仔（包括 make run 启动的）。岛仔收到 SIGTERM 会正常退出，顺带关掉 perl 子进程和邮箱连接。
if pgrep -x Daozai >/dev/null 2>&1; then
  echo "▸ 退出正在运行的岛仔"
  pkill -TERM -x Daozai || true
  for _ in $(seq 1 40); do
    pgrep -x Daozai >/dev/null 2>&1 || break
    sleep 0.25
  done
  pkill -KILL -x Daozai 2>/dev/null || true
fi

rm -rf "$DEST/Daozai.app"
ditto build/Daozai.app "$DEST/Daozai.app"
# 本机编译的应用不带隔离标记；保险起见再清一次，免得系统拦截。
xattr -dr com.apple.quarantine "$DEST/Daozai.app" 2>/dev/null || true
# 刷新包修改时间，让访达和启动台及时更新新替换的应用图标。
touch "$DEST/Daozai.app"

open "$DEST/Daozai.app" || { sleep 0.6; open -n "$DEST/Daozai.app"; }
echo "✓ 已安装到 $DEST/Daozai.app 并启动"
echo "  第一次以 .app 运行时，日历、短信（完全磁盘访问）等权限需要给「岛仔」重新允许一次；之前给「终端」的授权不会自动带过来。"
echo "  想开机自动启动：设置 → 通用 → 登录时启动。"
