#!/bin/bash
# Build the editable flat tree using the same licensed resources as the release.
set -euo pipefail
cd "$(dirname "$0")"
archive=Garman-2.2.8-source.zip
[[ "$(shasum -a 256 "$archive" | awk '{print $1}')" == "a04999652ac1c49b65a880b58552da97b61e99049b3255eddf512f663418cf03" ]] || { echo "Check the Garman source ZIP" >&2; exit 1; }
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
