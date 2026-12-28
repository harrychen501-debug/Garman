#!/bin/bash
# Build the editable flat tree using the same licensed resources as the release.
set -euo pipefail
cd "$(dirname "$0")"
archive=Garmean-2.0.6-source.zip
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "fd61a25d2abfcf5b07053117945688e81e0555e29daabdc6f11613f661d369d6" ]] || { echo "Check the Garmean source ZIP" >&2; exit 1; }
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
