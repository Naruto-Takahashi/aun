#!/bin/zsh
# aun.app の署名用に、自分だけが使う自己署名の証明書を、ログインキーチェーンに 1 回だけ作る。
# 同じ証明書で署名し続けると、ビルドし直してもマイク・カレンダーの許可が引き継がれる。
set -e
NAME="aun local signing"
if security find-identity -p codesigning | grep -q "$NAME"; then echo "もうあります: $NAME"; exit 0; fi
D=$(mktemp -d); trap 'command rm -rf "$D"' EXIT
cat > "$D/o.cnf" <<'EOF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=aun local signing
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
EOF
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$D/k.pem" -out "$D/c.pem" -days 3650 -config "$D/o.cnf" 2>/dev/null
openssl pkcs12 -export -inkey "$D/k.pem" -in "$D/c.pem" -out "$D/c.p12" -passout pass:aun
security import "$D/c.p12" -k ~/Library/Keychains/login.keychain-db -P aun -T /usr/bin/codesign
echo "作りました: $NAME"
