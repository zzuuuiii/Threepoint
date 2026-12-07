#!/bin/zsh
# Signiert das Update eines Releases, das GitHub Actions gebaut hat, und lädt die Signatur hoch.
# Erst danach bieten installierte Apps das Update an.
#   ./signieren.sh v0.3.0
set -e; cd "${0:a:h}"
TAG=${1:?Aufruf: ./signieren.sh <tag>}
T=$(mktemp -d); trap 'rm -rf $T' EXIT
gh release download "$TAG" -R zzuuuiii/Threepoint -p Threepoint.zip -D $T
swift werkzeug/signieren.swift $T/Threepoint.zip > $T/Threepoint.zip.sig
gh release upload "$TAG" -R zzuuuiii/Threepoint $T/Threepoint.zip.sig --clobber
echo "Signiert: $TAG"
