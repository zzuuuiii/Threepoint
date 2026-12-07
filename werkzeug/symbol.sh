#!/bin/zsh
# Übersetzt Ressourcen/Symbol.icon (Icon Composer) nach Ressourcen/Assets.car und Threepoint.icns.
# Neues macOS-Format, sonst setzt macOS das Symbol in einen grauen Rahmen (z. B. bei den Anmeldeobjekten).
# Braucht Xcode 26 oder neuer; das Ergebnis liegt im Repo, damit der Build auf GitHub ohne actool auskommt.
set -e; cd "${0:a:h}/.."
T=$(mktemp -d); cp -R Ressourcen/Symbol.icon $T/Threepoint.icon; mkdir $T/aus
xcrun actool $T/Threepoint.icon --compile $T/aus --platform macosx --minimum-deployment-target 15.0 \
  --app-icon Threepoint --output-partial-info-plist $T/p.plist >/dev/null
cp $T/aus/Assets.car $T/aus/Threepoint.icns Ressourcen/
rm -rf $T
