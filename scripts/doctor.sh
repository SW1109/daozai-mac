#!/usr/bin/env bash
# 检查开发环境。
cd "$(dirname "$0")/.."
ok=1
check() { if command -v "$1" >/dev/null 2>&1; then echo "✓ $1  $($1 --version 2>/dev/null | head -n1)"; else echo "✗ $1 未安装 —— $2"; ok=0; fi; }

if xcode-select -p >/dev/null 2>&1; then
  echo "✓ 开发者工具  $(xcode-select -p)"
else
  echo "✗ 开发者工具未安装 —— 运行 xcode-select --install，或从 App Store 安装 Xcode"
  ok=0
fi
check swift "随开发者工具一起安装"
check cargo "可选：curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh"

sw_vers 2>/dev/null | sed 's/^/  /'
if [[ $ok == 1 ]]; then echo "环境就绪：make run"; fi
