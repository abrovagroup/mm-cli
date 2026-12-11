# Společné kroky instalace do Androidu (načítá install-usb.sh).
SUPPORT="$HOME/Library/Application Support/MM CLI"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"

find_java() {
  if [ -z "${JAVA_HOME:-}" ]; then
    JAVA_HOME=$(/usr/libexec/java_home -v 17 2>/dev/null || true)
    for J in /opt/homebrew/opt/openjdk@17 /opt/homebrew/opt/openjdk; do
      [ -n "$JAVA_HOME" ] || { [ -x "$J/bin/java" ] && JAVA_HOME=$J; }
    done
    export JAVA_HOME
  fi
  [ -n "$JAVA_HOME" ] || { echo "Chybí Java (brew install openjdk@17)." >&2; return 1; }
}

# Poslední úspěšné APK z GitHub Actions do $1/MMCLI.apk.
download_apk() {
  for RUN in $(gh run list --workflow Android --limit 10 --json databaseId,conclusion --jq '.[] | select(.conclusion == "success") | .databaseId'); do
    if gh run download "$RUN" -n mmcli-android -D "$1" >/dev/null 2>&1; then
      echo "Sestavení z běhu $RUN" >&2
      return 0
    fi
  done
  echo "Na GitHubu zatím není hotové sestavení pro Android." >&2
  return 1
}

# Trvalý podpisový klíč (vznikne při první instalaci). Bez něj by se APK podepsalo pokaždé jiným
# klíčem a aktualizace by nešla nainstalovat přes starou verzi.
ensure_key() {
  KS="$SUPPORT/android-release.p12"
  PASSFILE="$SUPPORT/android-release.pass"
  [ -f "$KS" ] && return 0
  find_java
  echo "Vytvářím trvalý podpisový klíč $KS (zálohuj ho)." >&2
  umask 077
  openssl rand -hex 24 > "$PASSFILE"
  "$JAVA_HOME/bin/keytool" -genkeypair -storetype PKCS12 -keystore "$KS" -alias mmcli -keyalg EC -groupname secp256r1 \
    -validity 36500 -dname "CN=MM CLI" -storepass "$(cat "$PASSFILE")" -keypass "$(cat "$PASSFILE")" >&2
}

# Přepodepíše APK ($1 → $2) trvalým klíčem.
resign_apk() {
  ensure_key
  find_java
  APKSIGNER=$(ls -d "$SDK"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -1)
  [ -n "$APKSIGNER" ] || { echo "Chybí apksigner (Android SDK build-tools v $SDK)." >&2; return 1; }
  PATH="$JAVA_HOME/bin:$PATH" "$APKSIGNER" sign --ks "$SUPPORT/android-release.p12" --ks-type PKCS12 --ks-key-alias mmcli \
    --ks-pass "file:$SUPPORT/android-release.pass" --out "$2" "$1" >&2
  PATH="$JAVA_HOME/bin:$PATH" "$APKSIGNER" verify "$2" >&2
}

# Propojení s Macem: base64url JSON s klíčem, otiskem certifikátu a adresami, na kterých je tento Mac vidět.
setup_payload() {
  [ -f "$SUPPORT/config.json" ] && [ -f "$SUPPORT/cert.pem" ] || { echo "Nejdřív nainstalujte server: mac/install.sh" >&2; return 1; }
  TOKEN_MAC=$(plutil -extract token raw -o - "$SUPPORT/config.json")
  PORT_MAC=$(plutil -extract port raw -o - "$SUPPORT/config.json")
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
    TSDNS=$(tailscale status --self --json 2>/dev/null | plutil -extract Self.DNSName raw -o - - 2>/dev/null || true)
    add_host "${TSDNS%.}"
  fi
  [ -n "$HOSTS" ] || { echo "Nenašel jsem žádnou adresu tohoto Macu." >&2; return 1; }
  echo "Mac: $NAME, port $PORT_MAC, adresy:$HOSTS" >&2
  python3 -I - "$NAME" "$PORT_MAC" "$TOKEN_MAC" "$PIN" $HOSTS <<'PY'
import base64, json, sys
name, port, token, pin, *hosts = sys.argv[1:]
data = json.dumps({"name": name, "port": int(port), "token": token, "pin": pin, "hosts": hosts}, ensure_ascii=False)
print(base64.urlsafe_b64encode(data.encode()).decode().rstrip("="))
PY
}
