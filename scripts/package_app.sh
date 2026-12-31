#!/bin/bash
set -euo pipefail
export COPYFILE_DISABLE=1
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
destination="${1:-dist}"
mkdir -p "$destination"
destination=$(cd "$destination" && pwd -P)
app="$destination/Video Audio Merger.app"
archive="$destination/VideoAudioMerger-$version-macOS-$(uname -m)-adhoc.zip"
for path in "$app" "$archive"; do
    if [[ -e "$path" || -L "$path" ]]; then
        echo "Choose a new output folder to preserve the existing build." >&2
        exit 1
    fi
done

scratch=$(mktemp -d "$destination/.videoaudiomerger-build.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
swift build -c release --product VideoAudioMerger --scratch-path "$scratch/cache" -Xswiftc -gnone
binaries=$(swift build -c release --show-bin-path --scratch-path "$scratch/cache")
bundle="$scratch/Video Audio Merger.app"
resources="$bundle/Contents/Resources"
binary="$bundle/Contents/MacOS/VideoAudioMerger"
mkdir -p "$resources" "$bundle/Contents/MacOS" "$scratch/AppIcon.iconset"
swift scripts/AppIcon.swift "$scratch/AppIcon.iconset"
iconutil -c icns "$scratch/AppIcon.iconset" -o "$resources/AppIcon.icns"
cp -X LICENSE EXTERNAL-TOOLS.md "$resources/"
cp -X Info.plist "$bundle/Contents/"
cp -X "$binaries/VideoAudioMerger" "$binary"

# Check linked libraries before shipping and remove build-machine Swift search paths.
otool -L "$binary" > "$scratch/libraries"
if tail -n +2 "$scratch/libraries" | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
    echo "Unexpected dependency in the app executable." >&2
    exit 1
fi
codesign --remove-signature "$binary"
otool -l "$binary" | awk '
    /cmd LC_RPATH/ { readPath = 1 }
    readPath && $1 == "path" {
        sub(/^[[:space:]]+path /, "")
        sub(/ \(offset [0-9]+\)$/, "")
        if ($0 != "/usr/lib/swift") print
        readPath = 0
    }' > "$scratch/remove-paths"
while IFS= read -r entry; do
    install_name_tool -delete_rpath "$entry" "$binary"
done < "$scratch/remove-paths"
strip -S -x "$binary"
codesign --force --sign - --options runtime --timestamp=none "$bundle"
codesign --verify --strict --deep --verbose=2 "$bundle"
(cd "$scratch" && /usr/bin/zip -X -q -r package.zip "Video Audio Merger.app")
mv -n "$bundle" "$app"
mv -n "$scratch/package.zip" "$archive"
shasum -a 256 "$archive"
