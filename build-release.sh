#!/bin/bash
# Build the editable flat tree using the same licensed resources as the release.
set -euo pipefail
cd "$(dirname "$0")"
archive=Garman-2.2.7-source.zip
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "48c429d7c33076b62f31964303b948773cd9b152b0e9a5e2a18cd209ba112cfd" ]] || { echo "Check the Garman source ZIP" >&2; exit 1; }
[[ ! -e dist && ! -L dist ]] || { echo "Use a fresh checkout or move dist first" >&2; exit 1; }
stage="$(mktemp -d "$PWD/.garmean.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
unzip -q "$archive" 'Garmean/Resources/*' 'Garmean/build-release.sh' -d "$stage"
root="$stage/Garmean"
mkdir -p "$root/Sources"
cp ./*.swift "$root/Sources/"
cp LICENSE Info-Garmean.plist "$root/"
cp AppIcon.icns Analysis.zh-Hans.md "$root/Resources/"
cp en.json "$root/Resources/Localization/"
bash "$root/build-release.sh"
mv -n "$root/dist" .
[[ ! -e "$root/dist" ]]
