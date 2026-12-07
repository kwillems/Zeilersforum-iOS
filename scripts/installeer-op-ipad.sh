#!/bin/sh
# Bouwt een testversie van de app, ondertekend door het team van de vereniging, en zet hem op een
# aangesloten iPhone of iPad. Xcode registreert het toestel zo nodig zelf bij het team.
#
# Gebruik:  scripts/installeer-op-ipad.sh            (eerste aangesloten iPhone/iPad)
#           scripts/installeer-op-ipad.sh "Naam"     (een bepaald toestel, op naam of UDID)
#
# De testversie heeft een eigen bundle-ID (nl.zeilersforum.app.test), zodat hij naast de App Store-versie
# (nl.zeilersforum.app) kan staan. Met ZF_BUNDLE_ID=... kies je een andere.
set -e
BUNDLE_ID=${ZF_BUNDLE_ID:-nl.zeilersforum.app.test}
cd "$(dirname "$0")/.."

# Team: dat van de vereniging Zeilersforum.nl (KJ7BT2ZAKW). Met ZF_TEAM=... kies je een ander.
# Het account (app@zeilersforum.nl) moet in Xcode staan: Settings → Apple Accounts.
TEAM=${ZF_TEAM:-KJ7BT2ZAKW}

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
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration DEVELOPMENT_TEAM="$TEAM" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" -quiet build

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
