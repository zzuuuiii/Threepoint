#!/bin/zsh
# Signs the update of a release built on GitHub and uploads the signature.
# Only then do installed copies offer the update. The key is only in the keychain of the release Mac.
#   ./sign.sh v0.3.0
set -euo pipefail
cd "${0:A:h}"
TAG=${1:?usage: ./sign.sh <tag>}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
gh release download "$TAG" -R zzuuuiii/Threepoint -p Threepoint.zip -D "$T"
swift scripts/sign.swift "$T/Threepoint.zip" > "$T/Threepoint.zip.sig"
gh release upload "$TAG" -R zzuuuiii/Threepoint "$T/Threepoint.zip.sig" --clobber
echo "signed: $TAG"
