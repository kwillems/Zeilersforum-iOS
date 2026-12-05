#!/bin/sh
# Maakt de app-iconen uit art/iconen/icoon-<sleutel>.svg (dezelfde ontwerpen als in de Android-app,
# gemaakt met art/iconen/maak_iconen.py daar). Per variant:
#  - Assets.xcassets/AppIcon[-<SLEUTEL>].appiconset  (1024 px, zonder doorzichtigheid)
#  - Assets.xcassets/Icoon-<SLEUTEL>.imageset         (voorbeeld in Instellingen)
# Android snijdt het icoon bij tot het middelste deel (72 van 108); dat doet dit script ook.
# "a" (Klassiek) is het standaardicoon, zoals in de Android-app.
set -e
cd "$(dirname "$0")/.."
A=Zeilersforum/Resources/Assets.xcassets
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
for svg in art/iconen/icoon-*.svg; do
  key=$(basename "$svg" .svg | sed 's/icoon-//' | tr a-z A-Z)
  qlmanage -t -s 1024 -o "$TMP" "$svg" >/dev/null 2>&1
  png="$TMP/$(basename "$svg").png"
  sips -c 683 683 "$png" --out "$TMP/crop.png" >/dev/null
  sips -z 1024 1024 "$TMP/crop.png" --out "$TMP/big.png" >/dev/null
  sips -s format jpeg -s formatOptions 100 "$TMP/big.png" --out "$TMP/flat.jpg" >/dev/null
  if [ "$key" = "A" ]; then set_name=AppIcon; else set_name="AppIcon-$key"; fi
  mkdir -p "$A/$set_name.appiconset" "$A/Icoon-$key.imageset"
  sips -s format png "$TMP/flat.jpg" --out "$A/$set_name.appiconset/AppIcon.png" >/dev/null
  cat > "$A/$set_name.appiconset/Contents.json" <<JSON
{
  "images" : [ { "filename" : "AppIcon.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  sips -z 180 180 -s format png "$TMP/flat.jpg" --out "$A/Icoon-$key.imageset/icoon.png" >/dev/null
  cat > "$A/Icoon-$key.imageset/Contents.json" <<JSON
{
  "images" : [ { "filename" : "icoon.png", "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  echo "  $key → $set_name"
done
