#!/usr/bin/env bash
# 备份签名证书「Daozai Local Signing」到桌面（.p12，带密码）。
#
# 为什么要备份：别人装的岛仔只接受同一张证书签名的更新。证书丢了（换电脑、重装系统、删了钥匙串），
# 之后发布的版本就没法自动更新，用户只能手动重新下载。换电脑时在新电脑上双击 .p12 导入即可。
# .p12 里有私钥，不要上传到 GitHub，也不要发给别人。
set -euo pipefail
NAME="Daozai Local Signing"
OUT="$HOME/Desktop/daozai-signing.p12"

if ! security find-identity -v -p codesigning 2>/dev/null | grep "\"$NAME\"" >/dev/null; then
  echo "✗ 没有找到证书「${NAME}」，先运行 make signing-cert"
  exit 1
fi
echo "▸ 导出到 ${OUT}。系统会弹窗要钥匙串密码（一般是登录密码），然后在这里给备份文件设一个密码。"
security export -k "$HOME/Library/Keychains/login.keychain-db" -t identities -f pkcs12 -o "$OUT"
echo "✓ 已备份到 ${OUT}，请放到安全的地方（比如密码管理器或加密 U 盘）"
