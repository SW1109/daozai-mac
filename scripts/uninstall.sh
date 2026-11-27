#!/usr/bin/env bash
# 卸载岛仔。默认保留设置和歌词缓存；加 --all 一并删除（邮箱授权码在钥匙串里，需要在「钥匙串访问」里手动删除）。
set -euo pipefail

pkill -TERM -x Daozai 2>/dev/null || true
sleep 1
for dir in /Applications "$HOME/Applications"; do
  if [[ -d "$dir/Daozai.app" ]]; then
    rm -rf "$dir/Daozai.app"
    echo "✓ 已删除 $dir/Daozai.app"
  fi
done

if [[ "${1:-}" == "--all" ]]; then
  defaults delete io.github.daozai.mac 2>/dev/null || true
  rm -rf "$HOME/Library/Caches/io.github.daozai.mac" "$HOME/Library/Application Support/io.github.daozai.mac"
  echo "✓ 已删除设置和缓存。钥匙串里的邮箱授权码（服务名 io.github.daozai.mac.mail）请在「钥匙串访问」里手动删除。"
else
  echo "  设置和歌词缓存已保留；完全清除请运行：./scripts/uninstall.sh --all"
fi
echo "  已授予的权限可以在「系统设置 → 隐私与安全性」里移除。"
