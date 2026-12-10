#!/bin/sh
# Vloží do aplikace klíč a adresy tohoto Macu, podepíše ji vývojářským certifikátem z klíčenky
# a nahraje ji do spárovaného iPhonu přes Wi-Fi nebo USB. Nepotřebuje Xcode.
#   ios/scripts/sign-install.sh                       poslední úspěšné sestavení z GitHub Actions
#   ios/scripts/sign-install.sh --wifi [cesta/k/MMCLI-unsigned.zip]
#   ios/scripts/sign-install.sh --sign-only [cesta/k/MMCLI-unsigned.zip]   vytvoří .dev/MMCLI.ipa
# Potřebuje: nainstalovaný server (mac/install.sh), profil „iOS Team Provisioning Profile: *“ s tímto
# telefonem, k němu certifikát v klíčence, ideviceinstaller (brew install ideviceinstaller) a gh.
set -eu
umask 077
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
SUPPORT="$HOME/Library/Application Support/MM CLI"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
PB=/usr/libexec/PlistBuddy
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mmcli-ios.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# Vyber jeden cíl před stahováním a podpisem. Stejný UDID použije i instalátor.
MODE=auto
case ${1:-} in
  --wifi) MODE=wifi; shift ;;
  --usb) MODE=usb; shift ;;
  --sign-only) MODE=sign; shift ;;
esac
[ "$#" -le 1 ] || { echo "Použití: $0 [--wifi|--usb|--sign-only] [MMCLI-unsigned.zip]"; exit 2; }
if [ "$MODE" != sign ]; then
  USB=""
  WIFI=""
  if [ "$MODE" != wifi ]; then USB=$(idevice_id -l); fi
  if [ "$MODE" != usb ]; then WIFI=$(idevice_id -n); fi
  DEVICES=$(printf '%s\n' "$USB" "$WIFI" | awk 'NF' | sort -u)
  if [ -z "$DEVICES" ]; then
    echo "Žádný dostupný iPhone. Pro Wi-Fi odemkni telefon na stejné síti. Při prvním párování připoj kabel a ve Finderu zapni zobrazování iPhonu na Wi-Fi."
    exit 1
  fi
  UDID=${MM_UDID:-$DEVICES}
  if [ "$(printf '%s\n' "$UDID" | wc -l)" -ne 1 ]; then
    echo "Je dostupných více zařízení. Vyber jedno pomocí MM_UDID:"
    echo "$DEVICES"
    exit 1
  fi
  printf '%s\n' "$DEVICES" | grep -Fxq -- "$UDID" || { echo "Zvolený iPhone není dostupný."; exit 1; }
  if printf '%s\n' "$WIFI" | grep -Fxq -- "$UDID"; then MODE=wifi; else MODE=usb; fi
fi

# 0) Sestavení z GitHubu, pokud nebylo zadané.
ZIP=${1:-}
if [ -z "$ZIP" ]; then
  # Nejnovější běh, ve kterém aspoň jedno sestavení (arm64 nebo Intel) doběhlo.
  for RUN in $(gh run list --workflow iPhone --limit 10 --json databaseId,status --jq '.[] | select(.status == "completed") | .databaseId'); do
    rm -rf .dev/ios-build
    mkdir -p .dev/ios-build
    if gh run download "$RUN" -p "mmcli-ios-unsigned*" -D .dev/ios-build >/dev/null 2>&1; then
      ZIP=$(find .dev/ios-build -name MMCLI-unsigned.zip | head -1)
      [ -n "$ZIP" ] && { echo "Sestavení z běhu $RUN"; break; }
    fi
  done
  [ -n "$ZIP" ] || { echo "Na GitHubu zatím není hotové sestavení."; exit 1; }
fi

# 1) Nastavení připojení: klíč, otisk certifikátu serveru a adresy, na kterých je tento Mac vidět.
[ -f "$SUPPORT/config.json" ] && [ -f "$SUPPORT/cert.pem" ] || { echo "Nejdřív nainstalujte server: mac/install.sh"; exit 1; }
TOKEN=$(plutil -extract token raw -o - "$SUPPORT/config.json")
PORT=$(plutil -extract port raw -o - "$SUPPORT/config.json")
PIN=$(openssl x509 -in "$SUPPORT/cert.pem" -outform der | shasum -a 256 | cut -d' ' -f1)
NAME=${MM_NAME:-$(system_profiler SPHardwareDataType 2>/dev/null | awk -F': ' '/Model Name/ {print $2; exit}')}
NAME=${NAME:-Mac}

HOSTS=""
add_host() {
  [ -n "$1" ] || return 0
  case " $HOSTS " in *" $1 "*) ;; *) HOSTS="$HOSTS $1" ;; esac
}
for IF in $(ifconfig -l); do
  case $IF in en*) add_host "$(ipconfig getifaddr "$IF" 2>/dev/null || true)" ;; esac
done
LOCAL=$(scutil --get LocalHostName 2>/dev/null || true)
[ -n "$LOCAL" ] && add_host "$LOCAL.local"
if command -v tailscale >/dev/null 2>&1; then
  add_host "$(tailscale ip -4 2>/dev/null | head -1 || true)"
  tailscale status --self --json > "$WORK/ts.json" 2>/dev/null || true
  TSNAME=$(plutil -extract Self.DNSName raw -o - "$WORK/ts.json" 2>/dev/null || true)
  add_host "${TSNAME%.}"
fi
[ -n "$HOSTS" ] || { echo "Nenašel jsem žádnou adresu tohoto Macu."; exit 1; }

CFG="$WORK/MMConfig.plist"
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
  echo '<plist version="1.0"><dict>'
  echo "  <key>name</key><string>$NAME</string>"
  echo "  <key>port</key><integer>$PORT</integer>"
  echo "  <key>token</key><string>$TOKEN</string>"
  echo "  <key>pin</key><string>$PIN</string>"
  echo '  <key>hosts</key><array>'
  for H in $HOSTS; do echo "    <string>$H</string>"; done
  echo '  </array>'
  echo '</dict></plist>'
} > "$CFG"
plutil -lint -s "$CFG"
echo "Mac: $NAME, port $PORT, adresy:$HOSTS"

# 2) Profil: vývojářský, pro libovolnou aplikaci týmu.
PROFILE=""
for f in "$PROFILES"/*.mobileprovision; do
  security cms -D -i "$f" > "$WORK/p.plist" 2>/dev/null || continue
  if [ "$($PB -c "Print :Name" "$WORK/p.plist" 2>/dev/null || true)" = "iOS Team Provisioning Profile: *" ]; then
    PROFILE=$f
    cp "$WORK/p.plist" "$WORK/profile.plist"
  fi
done
[ -n "$PROFILE" ] || { echo "Nenašel jsem vývojářský profil pro libovolnou aplikaci."; exit 1; }
TEAM=$($PB -c "Print :TeamIdentifier:0" "$WORK/profile.plist")
echo "Profil platí do: $($PB -c "Print :ExpirationDate" "$WORK/profile.plist")"

# 3) Telefon musí být připojený a v profilu.
if [ "$MODE" != sign ]; then
  plutil -extract ProvisionedDevices xml1 -o - "$WORK/profile.plist" | grep -Fqi "<string>$UDID</string>" || { echo "Připojený iPhone v profilu není, je potřeba ho zaregistrovat."; exit 1; }
fi

# 4) Certifikát z profilu, který je v klíčence a platí nejdéle.
IDENT=""
BEST=0
i=0
while $PB -c "Print :DeveloperCertificates:$i" "$WORK/profile.plist" > "$WORK/c.der" 2>/dev/null; do
  HASH=$(openssl x509 -inform der -in "$WORK/c.der" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')
  END=$(openssl x509 -inform der -in "$WORK/c.der" -noout -enddate | sed 's/notAfter=//')
  ENDS=$(LC_ALL=C date -j -f "%b %e %T %Y %Z" "$END" +%s 2>/dev/null || echo 0)   # anglické měsíce i v češtině
  if [ "$ENDS" -gt "$(date +%s)" ] && [ "$ENDS" -gt "$BEST" ] && security find-identity -v -p codesigning | grep -q "$HASH"; then
    IDENT=$HASH
    BEST=$ENDS
    CERT_END=$END
  fi
  i=$((i + 1))
done
[ -n "$IDENT" ] || { echo "V klíčence není platný certifikát, který by k profilu patřil."; exit 1; }
echo "Certifikát platí do: $CERT_END"

# 5) Vložit nastavení a podepsat: nejdřív vnořené knihovny, pak aplikace s oprávněními.
ditto -x -k "$ZIP" "$WORK/in"
APP=$(find "$WORK/in" -maxdepth 2 -name "*.app" | head -1)
[ -d "$APP" ] || { echo "V balíčku není aplikace."; exit 1; }
BUNDLE=$($PB -c "Print :CFBundleIdentifier" "$APP/Info.plist")
cp "$CFG" "$APP/MMConfig.plist"
cp "$PROFILE" "$APP/embedded.mobileprovision"
cat > "$WORK/ent.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$TEAM.$BUNDLE</string>
  <key>com.apple.developer.team-identifier</key><string>$TEAM</string>
  <key>get-task-allow</key><true/>
  <key>keychain-access-groups</key><array><string>$TEAM.$BUNDLE</string></array>
</dict></plist>
EOF
find "$APP" -depth \( -name "*.framework" -o -name "*.dylib" -o -name "*.appex" -o -name "*.bundle" \) -print | while read -r item; do
  codesign --force --sign "$IDENT" --timestamp=none "$item"
done
codesign --force --sign "$IDENT" --timestamp=none --entitlements "$WORK/ent.plist" --generate-entitlement-der "$APP"
codesign --verify --deep --strict "$APP"
echo "Podepsáno: $BUNDLE"

# 6) Balíček a instalace.
mkdir -p "$WORK/Payload" .dev
mv "$APP" "$WORK/Payload/MMCLI.app"
(cd "$WORK" && zip -qry MMCLI.ipa Payload)
cp "$WORK/MMCLI.ipa" .dev/MMCLI.ipa
chmod 600 .dev/MMCLI.ipa   # obsahuje klíč k Macu
if [ "$MODE" = sign ]; then
  echo "Podepsaný balíček pro instalaci: .dev/MMCLI.ipa"
  exit 0
fi
echo "Nahrávám do telefonu ($MODE)…"
if [ "$MODE" = wifi ]; then
  ideviceinstaller -n -u "$UDID" install "$WORK/MMCLI.ipa"
else
  ideviceinstaller -u "$UDID" install "$WORK/MMCLI.ipa"
fi
echo "Hotovo. MM CLI je v telefonu."
