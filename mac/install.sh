#!/bin/sh
# Nainstaluje (nebo aktualizuje) MM CLI Server na tento Mac:
#   1. při prvním spuštění vytvoří tajný klíč a certifikát (~/Library/Application Support/MM CLI),
#   2. sestaví server a uloží ho jako /Applications/MM CLI Server.app,
#   3. zapne spouštění po přihlášení (LaunchAgent) a server spustí.
#   mac/install.sh            instalace / aktualizace
#   mac/install.sh --remove   vypnout a odebrat (klíče zůstanou)
set -eu
cd "$(dirname "$0")"
LABEL=com.abrovagroup.mmcli.server
SUPPORT="$HOME/Library/Application Support/MM CLI"
LOGS="$HOME/Library/Logs/MM CLI"
APP="/Applications/MM CLI Server.app"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [ "${1:-}" = "--remove" ]; then
  launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
  rm -f "$AGENT"
  rm -rf "$APP"
  echo "Server odebrán. Klíče zůstaly v $SUPPORT."
  exit 0
fi

mkdir -p "$SUPPORT" "$LOGS"
chmod 700 "$SUPPORT"

# 1) Klíč a certifikát. Vytvoří se jen jednou, aplikace v telefonu má jejich otisk.
if [ ! -f "$SUPPORT/config.json" ]; then
  (
    umask 077
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
      -keyout "$SUPPORT/key.pem" -out "$SUPPORT/cert.pem" -days 3650 -subj "/CN=MM CLI" \
      -addext "extendedKeyUsage=serverAuth" -addext "keyUsage=digitalSignature" 2>/dev/null
    PASS=$(openssl rand -hex 24)
    TOKEN=$(openssl rand -hex 32)
    openssl pkcs12 -export -inkey "$SUPPORT/key.pem" -in "$SUPPORT/cert.pem" -name "MM CLI" \
      -out "$SUPPORT/identity.p12" -passout "pass:$PASS"
    rm -f "$SUPPORT/key.pem"
    printf '{"port":7722,"token":"%s","p12Password":"%s"}\n' "$TOKEN" "$PASS" > "$SUPPORT/config.json"
  )
  echo "Vytvořen nový klíč a certifikát."
fi

# 2) Sestavení a podpis. Stálý podpis (Developer ID) drží v Soukromí oprávnění i po aktualizaci.
rm -rf build
mkdir -p "build/MM CLI Server.app/Contents/MacOS"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos15.0" main.swift Desktop.swift -o "build/MM CLI Server.app/Contents/MacOS/mmcli-server"
cp Info.plist "build/MM CLI Server.app/Contents/Info.plist"
IDENT=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
if [ -n "$IDENT" ]; then
  codesign --force --timestamp=none --identifier "$LABEL" --sign "$IDENT" "build/MM CLI Server.app"
else
  echo "Upozornění: chybí certifikát Developer ID, podpis je dočasný (Plný přístup k disku bude po každé aktualizaci potřeba povolit znovu)."
  codesign --force --identifier "$LABEL" --sign - "build/MM CLI Server.app"
fi

# 3) Výměna aplikace a spuštění.
launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
rm -rf "$APP"
ditto "build/MM CLI Server.app" "$APP"

cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/mmcli-server</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>5</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOGS/server.log</string>
  <key>StandardErrorPath</key><string>$LOGS/server.log</string>
</dict>
</plist>
EOF
launchctl bootstrap "$DOMAIN" "$AGENT"

PORT=$(plutil -extract port raw -o - "$SUPPORT/config.json")
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Server běží na portu $PORT. Záznam: $LOGS/server.log"
    exit 0
  fi
  sleep 0.5
done
echo "Server se nespustil, poslední řádky záznamu:"
tail -20 "$LOGS/server.log"
exit 1
