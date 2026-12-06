#!/bin/sh
# Bouwt de app, ondertekent hem met je eigen Apple Development-certificaat en zet hem op een
# aangesloten iPhone of iPad. Nodig na 7 dagen met een gratis Apple ID (dan verloopt de ondertekening).
#
# Gebruik:  scripts/installeer-op-ipad.sh            (eerste aangesloten iPhone/iPad)
#           scripts/installeer-op-ipad.sh "Naam"     (een bepaald toestel, op naam of UDID)
#
# Je team-ID wordt uit je certificaat gehaald en staat dus niet in de repo.
#
# De bundle-ID is hier nl.kwillems.zeilersforum, niet die van de App Store-versie (nl.zeilersforum.app):
# een ID die een persoonlijk team eenmaal gebruikt, kan de vereniging niet meer registreren. Met
# ZF_BUNDLE_ID=... kies je een andere.
set -e
BUNDLE_ID=${ZF_BUNDLE_ID:-nl.kwillems.zeilersforum}
cd "$(dirname "$0")/.."

# Team-ID: de OU van het Apple Development-certificaat in de sleutelhanger.
TEAM=$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU=\([A-Z0-9]*\).*/\1/p' | head -1)
if [ -z "$TEAM" ]; then
  echo "Geen Apple Development-certificaat gevonden."
  echo "Zet je Apple ID in Xcode: Settings → Accounts, en maak daar een Apple Development-certificaat."
  exit 1
fi

# Toestel: een echt (geen gesimuleerd) toestel dat verbonden is.
JSON=$(mktemp)
trap 'rm -f "$JSON"' EXIT
xcrun devicectl list devices --json-output "$JSON" >/dev/null 2>&1
DEVICE=$(python3 - "$JSON" "$1" <<'PY'
import json, sys
want = sys.argv[2] if len(sys.argv) > 2 else ""
devs = json.load(open(sys.argv[1]))["result"]["devices"]
for d in devs:
    hw, props = d.get("hardwareProperties", {}), d.get("deviceProperties", {})
    if hw.get("reality") != "physical":
        continue
    name, udid = props.get("name", ""), hw.get("udid", "")
    if want and want not in (name, udid):
        continue
    print(f"{udid}\t{name}")
    break
PY
)
if [ -z "$DEVICE" ]; then
  echo "Geen aangesloten iPhone of iPad gevonden${1:+ met de naam \"$1\"}."
  echo "Sluit hem aan, ontgrendel hem en vertrouw deze Mac; zet Ontwikkelaarsmodus aan."
  exit 1
fi
UDID=$(printf '%s' "$DEVICE" | cut -f1)
NAME=$(printf '%s' "$DEVICE" | cut -f2)
echo "Toestel: $NAME ($UDID), team $TEAM"

[ -d Zeilersforum.xcodeproj ] || xcodegen

echo "Bouwen…"
# Release: geoptimaliseerd. Een Debug-versie scrolt merkbaar minder vlot, en het lezen van de pagina's
# (SwiftSoup) is daarin vele malen trager.
xcodebuild -project Zeilersforum.xcodeproj -scheme Zeilersforum -configuration Release \
  -destination "id=$UDID" -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" -quiet build

APP=build/DerivedData/Build/Products/Release-iphoneos/Zeilersforum.app
echo "Installeren…"
xcrun devicectl device install app --device "$UDID" "$APP" >/dev/null

echo "Starten…"
if xcrun devicectl device process launch --device "$UDID" "$BUNDLE_ID" >/dev/null 2>&1; then
  echo "Klaar: de app draait op $NAME."
else
  echo "Geïnstalleerd, maar starten lukte niet. Is het toestel vergrendeld, of moet je de"
  echo "ontwikkelaar nog vertrouwen (Instellingen → Algemeen → VPN en apparaatbeheer)?"
fi
