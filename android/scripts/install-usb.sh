#!/bin/sh
# Instalace MM CLI do Androidu kabelem: stáhne poslední APK z GitHub Actions (nebo vezme zadané),
# přepodepíše ho trvalým klíčem, nainstaluje přes adb a rovnou aplikaci propojí s tímto Macem.
# V telefonu musí být zapnuté Ladění přes USB (u Xiaomi i „Instalace přes USB“).
#   android/scripts/install-usb.sh                    poslední úspěšné sestavení z GitHubu
#   android/scripts/install-usb.sh cesta/k/MMCLI.apk
#   android/scripts/install-usb.sh --setup-only       jen znovu propojit s Macem (nové adresy, nový klíč)
set -eu
cd "$(dirname "$0")/../.."
. android/scripts/common.sh
ADB=$(command -v adb || echo "$SDK/platform-tools/adb")
[ -x "$ADB" ] || { echo "Chybí adb (Android SDK platform-tools)."; exit 1; }

if [ -z "$("$ADB" devices | awk 'NR > 1 && $2 == "device"')" ]; then
  echo "Čekám na telefon (Ladění přes USB, v telefonu potvrdit „Povolit ladění“)…"
  "$ADB" wait-for-usb-device
fi
SERIAL=${ANDROID_SERIAL:-$("$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1; exit }')}
echo "Telefon: $("$ADB" -s "$SERIAL" shell getprop ro.product.model | tr -d '\r') (Android $("$ADB" -s "$SERIAL" shell getprop ro.build.version.release | tr -d '\r'))"

if [ "${1:-}" != "--setup-only" ]; then
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/mmcli-android.XXXXXX")
  trap 'rm -rf "$WORK"' EXIT INT TERM
  if [ -n "${1:-}" ]; then
    cp "$1" "$WORK/unsigned.apk"
  else
    download_apk "$WORK/download"
    mv "$WORK/download/MMCLI.apk" "$WORK/unsigned.apk"
  fi
  resign_apk "$WORK/unsigned.apk" "$WORK/MMCLI.apk"
  if ! "$ADB" -s "$SERIAL" install -r "$WORK/MMCLI.apk" > "$WORK/install.log" 2>&1; then
    cat "$WORK/install.log"
    if grep -q INSTALL_FAILED_UPDATE_INCOMPATIBLE "$WORK/install.log"; then
      echo "V telefonu je MM CLI podepsaná jiným klíčem. Odinstaluj ji a spusť znovu (relace na Macu poběží dál)."
    elif grep -q INSTALL_FAILED_USER_RESTRICTED "$WORK/install.log"; then
      echo "Telefon instalaci zamítl: u Xiaomi zapni v Možnostech pro vývojáře „Instalace přes USB“ (nebo potvrď dotaz v telefonu)."
    fi
    exit 1
  fi
  echo "Nainstalováno."
fi

PAYLOAD=$(setup_payload)
"$ADB" -s "$SERIAL" shell "am start -n com.abrovagroup.mmcli/.MainActivity --es mmcli_setup '$PAYLOAD'" >/dev/null
echo "MM CLI je otevřená a propojená s Macem."
