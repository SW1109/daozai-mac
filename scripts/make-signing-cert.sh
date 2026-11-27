#!/usr/bin/env bash
# 生成本机自签名的代码签名证书「Daozai Local Signing」，只需要运行一次。
#
# 为什么需要：临时签名（codesign -s -）每次打包身份都会变，系统会把新版本当成另一个应用，
# 日历、完全磁盘访问、钥匙串等授权可能要重新给。用固定证书签名后，重新打包不会丢权限。
# 证书只存在本机登录钥匙串里，只能用于本机，不能用来分发给别人。
set -euo pipefail

NAME="Daozai Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning 2>/dev/null | grep "\"$NAME\"" >/dev/null; then
  echo "✓ 已有签名证书「${NAME}」，无需重复生成"
  exit 0
fi

OPENSSL=/usr/bin/openssl
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

echo "▸ 生成证书"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" >/dev/null 2>&1

PASS="daozai-$RANDOM$RANDOM"
LEGACY=()
# OpenSSL 3 默认的 p12 加密方式「钥匙串」读不了，需要 -legacy；系统自带的 LibreSSL 没有这个参数也不需要。
if "$OPENSSL" version 2>/dev/null | grep "^OpenSSL 3" >/dev/null; then LEGACY=(-legacy); fi
"$OPENSSL" pkcs12 -export ${LEGACY[@]+"${LEGACY[@]}"} -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/cert.p12" -passout "pass:$PASS" >/dev/null 2>&1

echo "▸ 导入登录钥匙串"
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "▸ 设为可信的代码签名证书：系统会弹出对话框，请输入这台 Mac 的登录密码"
security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

if security find-identity -v -p codesigning | grep "\"$NAME\"" >/dev/null; then
  echo "✓ 已生成「${NAME}」。之后 make bundle / make install 会自动用它签名。"
  echo "  第一次签名时可能弹窗询问「codesign 想要使用钥匙串中的密钥」，点「始终允许」。"
else
  echo "✗ 证书已导入但还不能用于签名。可以打开「钥匙串访问」，找到「${NAME}」，把「代码签名」设为「始终信任」。"
  exit 1
fi
