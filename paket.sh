#!/bin/zsh
# Baut Threepoint.app für Apple Silicon und Intel und packt sie als ZIP (für GitHub-Releases und CI).
#   ./paket.sh            → build/Threepoint.app und build/Threepoint.zip
set -e; cd "${0:a:h}"
B=build; A=$B/Threepoint.app
rm -rf $B; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp Info.plist $A/Contents/
cp Ressourcen/AppIcon.icns $A/Contents/Resources/
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos15.0 Quellen/*.swift -lsqlite3 -o $B/threepoint-$arch
done
lipo -create $B/threepoint-arm64 $B/threepoint-x86_64 -output $A/Contents/MacOS/threepoint
rm $B/threepoint-*
codesign --force --deep -s - $A
ditto -c -k --keepParent $A $B/Threepoint.zip
echo "Fertig: $B/Threepoint.zip"
