#!/bin/zsh
# Baut Threepoint.app und startet sie neu. App-Symbol: Ressourcen/Symbol.icon, danach werkzeug/symbol.sh.
#   ./bauen.sh                    bauen, nach ~/Claude/Werkzeuge/Apps.noindex installieren, starten
#   ./bauen.sh vorschau DATEI.png nur bauen und Symbole und Liste unsichtbar als Bild schreiben
set -e; cd "${0:a:h}"
B=~/Library/Caches/Claude/Threepoint; A=$B/Threepoint.app; Z=~/Claude/Werkzeuge/Apps.noindex/Threepoint.app
rm -rf $A; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp Info.plist $A/Contents/
cp Ressourcen/Assets.car Ressourcen/Threepoint.icns Ressourcen/Toene/*.caf $A/Contents/Resources/
# Leere Sprachordner: macOS wählt damit Deutsch oder Englisch (auch die Sprache pro App in den Systemeinstellungen)
mkdir -p $A/Contents/Resources/de.lproj $A/Contents/Resources/en.lproj
swiftc -O -target arm64-apple-macos15.0 Quellen/*.swift -lsqlite3 -o $A/Contents/MacOS/threepoint
codesign --force -s - $A
if [[ "$1" == vorschau ]]; then $A/Contents/MacOS/threepoint --vorschau "$2"; exit 0; fi
pkill -x threepoint 2>/dev/null || true
rm -rf $Z; ditto $A $Z
open -g $Z
