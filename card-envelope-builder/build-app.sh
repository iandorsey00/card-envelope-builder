#!/bin/bash
set -euo pipefail

builder_dir=$(cd -- "$(dirname -- "$0")" && pwd)
destination=${1:-"$builder_dir/../Card & Envelope Builder.zip"}
if [[ ($destination != *.app && $destination != *.zip) || -e $destination || -L $destination ]]; then
    echo "Choose a new destination ending in .app or .zip." >&2
    exit 1
fi

build_dir=$(mktemp -d -t card-envelope-builder)
trap 'rm -rf -- "$build_dir"' EXIT
binary=${CARD_ENVELOPE_BINARY:-}
if [[ -z $binary ]]; then
    swift build --package-path "$builder_dir" --scratch-path "$build_dir/build" --configuration release
    binary="$build_dir/build/release/card-envelope-builder"
fi

package_dir="$build_dir/package"
app="$package_dir/Card & Envelope Builder.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Profiles"
install -m 0755 "$binary" "$app/Contents/MacOS/card-envelope-builder"
install -m 0755 "$builder_dir/../update-app.sh" "$app/Contents/Resources/update-app.sh"
cp "$builder_dir/Resources/Info.plist" "$app/Contents/Info.plist"
if [[ -f "$builder_dir/Resources/AppIcon.icns" ]]; then
    cp "$builder_dir/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
fi
for profile in letter-plain.v1 letter-cardstock.v1 letter-cardstock-rear.v1 \
    envelope-6x9.v1 envelope-6x9-cassette2.v1; do
    cp "$builder_dir/../et8550-printing/profiles/$profile.json" "$app/Contents/Resources/Profiles/"
done
/usr/bin/plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
staged=$app
if [[ $destination == *.zip ]]; then
    staged="$build_dir/builder.zip"
    cp "$builder_dir/Resources/Pine and Finch.cardenv" "$package_dir/"
    /usr/bin/ditto -c -k "$package_dir" "$staged"
fi
mv -n -- "$staged" "$destination"
if [[ -e $staged ]]; then
    echo "The destination appeared during the build. The existing app was preserved." >&2
    exit 1
fi
printf '%s\n' "$destination"
