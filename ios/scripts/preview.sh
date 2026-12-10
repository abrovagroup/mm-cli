#!/bin/sh
# Náhledy obrazovek ze simulátoru iPhonu (běží v GitHub Actions, workflow „iPhone náhled“).
# Spustí MM CLI Server se zkušebním klíčem, aplikaci v simulátoru připojí k němu a vyfotí
# několik stavů (aplikace je umí ukázat sama, parametry -MMDemo…).
#   ios/scripts/preview.sh cesta/k/MMCLI.app výstupní/složka
set -eu
APP=$1
OUT=$2
cd "$(dirname "$0")/../.."
mkdir -p "$OUT"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mmcli-preview.XXXXXX")
trap 'kill $SERVER 2>/dev/null || true' EXIT

# 1) Server na Macu (runneru) se zkušebním certifikátem.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout "$WORK/key.pem" \
  -out "$WORK/cert.pem" -days 2 -subj "/CN=MM CLI preview" 2>/dev/null
PASS=$(openssl rand -hex 16)
TOKEN=$(openssl rand -hex 32)
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -out "$WORK/identity.p12" -passout "pass:$PASS"
printf '{"port":7722,"token":"%s","p12Password":"%s"}\n' "$TOKEN" "$PASS" > "$WORK/config.json"
PIN=$(openssl x509 -in "$WORK/cert.pem" -outform der | shasum -a 256 | cut -d' ' -f1)
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos15.0" mac/main.swift mac/Desktop.swift -o "$WORK/server"
MMCLI_HOME="$WORK" "$WORK/server" > "$OUT/server.log" 2>&1 &
SERVER=$!

# 2) Nastavení připojení do aplikace (simulátor sdílí síť s Macem).
cat > "$APP/MMConfig.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>name</key><string>Mac mini</string>
  <key>port</key><integer>7722</integer>
  <key>token</key><string>$TOKEN</string>
  <key>pin</key><string>$PIN</string>
  <key>hosts</key><array><string>127.0.0.1</string></array>
</dict></plist>
EOF

# 3) Simulátor: nejnovější iPhone Pro, softwarová klávesnice, čas 9:41.
DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)["devices"]
runtimes = sorted((r for r in data if "iOS" in r), key=lambda r: [int(x) for x in r.split("iOS-")[-1].split("-")])
for runtime in reversed(runtimes):
    phones = [d for d in data[runtime] if d["name"].startswith("iPhone")]
    pro = [d for d in phones if "Pro" in d["name"] and "Max" not in d["name"]]
    pick = (pro or phones)
    if pick:
        print(pick[-1]["udid"]); break
')
[ -n "$DEVICE" ] || { echo "Žádný simulátor iPhonu."; exit 1; }
xcrun simctl list devices | grep "$DEVICE"
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false || true
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl ui "$DEVICE" appearance dark || true
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiBars 3 --cellularBars 4 2>/dev/null || true
xcrun simctl install "$DEVICE" "$APP"
BUNDLE=com.abrovagroup.mmcli

shot() {
  NAME=$1
  WAIT=$2
  shift 2
  xcrun simctl terminate "$DEVICE" "$BUNDLE" 2>/dev/null || true
  sleep 1
  xcrun simctl launch "$DEVICE" "$BUNDLE" -MMDemo "$@" > /dev/null
  sleep "$WAIT"
  xcrun simctl io "$DEVICE" screenshot "$OUT/$NAME.png" > /dev/null
  echo "náhled: $NAME"
}

shot 0-cteni 8 -MMReader
shot 1-karty 9
shot 2-klavesnice 9 -MMFirst -MMKeyboard
shot 3-bublina 8 -MMFirst -MMToast
shot 4-napsat 9 -MMComposer
shot 5-prikazy 9 -MMSnippets
shot 6-nastaveni 9 -MMSettings
xcrun simctl spawn "$DEVICE" defaults write "$BUNDLE" themeID papir
shot 7-papir 9 -MMFirst
xcrun simctl spawn "$DEVICE" defaults write "$BUNDLE" themeID pulnoc
shot 8-pulnoc 9 -MMKeyboard
ls -la "$OUT"
