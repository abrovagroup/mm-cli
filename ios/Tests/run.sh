#!/bin/sh
# Zkouška spojení aplikace se serverem na tomto Macu, bez iPhonu.
# Spustí server se zkušebním certifikátem na portu 7799 a proti němu ios/Tests/main.swift.
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mmcli-test.XXXXXX")
trap 'kill $SERVER 2>/dev/null || true; rm -rf "$WORK"' EXIT

openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/key.pem" \
  -out "$WORK/cert.pem" -days 30 -subj "/CN=MM CLI test" 2>/dev/null
PASS=$(openssl rand -hex 16)
TOKEN=$(openssl rand -hex 32)
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/identity.p12" -passout "pass:$PASS"
printf '{"port":7799,"token":"%s","p12Password":"%s"}\n' "$TOKEN" "$PASS" > "$WORK/config.json"
PIN=$(openssl x509 -in "$WORK/cert.pem" -outform der | shasum -a 256 | cut -d' ' -f1)

swiftc -O -swift-version 5 -target arm64-apple-macos15.0 mac/main.swift mac/Desktop.swift -o "$WORK/server"
swiftc -swift-version 5 -target arm64-apple-macos15.0 \
  ios/Sources/AppConfig.swift ios/Sources/AgentScreen.swift ios/Sources/Connection.swift ios/Tests/main.swift -o "$WORK/test"

MMCLI_HOME="$WORK" "$WORK/server" > "$WORK/server.log" 2>&1 &
SERVER=$!
sleep 0.5
status=0
MM_PORT=7799 MM_TOKEN="$TOKEN" MM_PIN="$PIN" "$WORK/test" || status=$?
echo "--- záznam serveru"
cat "$WORK/server.log"
exit $status
