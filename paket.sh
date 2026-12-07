#!/bin/zsh
# Baut Threepoint.app für Apple Silicon und Intel und packt sie als ZIP (Updater) und DMG (Download).
#   ./paket.sh            → build/Threepoint.app, build/Threepoint.zip, build/Threepoint.dmg
set -e; cd "${0:a:h}"
B=build; A=$B/Threepoint.app
rm -rf $B; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp Info.plist $A/Contents/
cp Ressourcen/Assets.car Ressourcen/Threepoint.icns Ressourcen/Toene/*.caf $A/Contents/Resources/
# Leere Sprachordner: macOS wählt damit Deutsch oder Englisch (auch die Sprache pro App in den Systemeinstellungen)
mkdir -p $A/Contents/Resources/de.lproj $A/Contents/Resources/en.lproj
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos15.0 Quellen/*.swift -lsqlite3 -o $B/threepoint-$arch
done
lipo -create $B/threepoint-arm64 $B/threepoint-x86_64 -output $A/Contents/MacOS/threepoint
rm $B/threepoint-*
codesign --force --deep -s - $A
ditto -c -k --keepParent $A $B/Threepoint.zip
# DMG: App, Pfeil zu Programme und Hinweis zum ersten Start (Gestaltung in dmg/)
DMGBUILD=$(command -v dmgbuild || true)
[[ -z $DMGBUILD ]] && python3 -m venv "$B/venv" >/dev/null && "$B/venv/bin/pip" install -q dmgbuild && DMGBUILD="$PWD/$B/venv/bin/dmgbuild"
if [[ -n $DMGBUILD ]]; then
  "$DMGBUILD" -s dmg/settings.py -D app=$A -D filesystem=HFS+ -D format=UDZO Threepoint $B/Threepoint.dmg >/dev/null
else
  D=$B/dmg; mkdir -p $D; cp -R $A $D/; ln -s /Applications $D/Applications
  hdiutil create -quiet -volname Threepoint -srcfolder $D -fs HFS+ -format UDZO -ov $B/Threepoint.dmg
  rm -rf $D
fi
echo "Fertig: $B/Threepoint.zip und $B/Threepoint.dmg"
