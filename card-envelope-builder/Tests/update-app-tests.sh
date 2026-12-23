#!/bin/bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/../.." && pwd)
# Source the installer functions so network failures and a forced rename error can be injected in isolation.
source "$root/update-app.sh"
zip=$1
scratch=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf -- "$scratch"' EXIT
/bin/mkdir "$scratch/new" "$scratch/live" "$scratch/state" "$scratch/local"
host_arch=$(host_architecture)
app="$scratch/live/$app_name"
candidate=""
stage_archive "$zip" "$scratch/new" 0.8.0
new=$candidate
/bin/mkdir "$scratch/success"
/usr/bin/ditto "$new" "$app"
/usr/libexec/PlistBuddy -c 'Set CFBundleShortVersionString 0.7.0' "$app/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$app"
verify_bundle "$app" 0.7.0 "$host_arch"
installed=0.7.0
printf '%s\n' '{"fictional":"Example address book"}' > "$scratch/local/AddressBook.json"
printf '%s\n' 'Fictional preferences' > "$scratch/local/preferences"
printf '%s\n' 'Fictional template' > "$scratch/local/project.cardenvtemplate"
printf '%s\n' 'Fictional project' > "$scratch/local/project.cardenv"
/usr/bin/ditto "$scratch/local" "$scratch/local-original"

must_fail() {
    status=0
    ( set -e; "$@" ) || status=$?
    [[ $status != 0 ]] || { echo "Expected failure: $1"; exit 1; }
    [[ $(plist_value "$app" CFBundleShortVersionString) == 0.7.0 ]]
}

printf '%s\n' 'not a ZIP' > "$scratch/bad.zip"
must_fail stage_archive "$scratch/bad.zip" "$scratch/success" 0.8.0

size=$(/usr/bin/stat -f %z "$zip")
hash=$(digest_of "$zip")
cat > "$scratch/metadata.json" <<JSON
{"tag_name":"v0.8.0","draft":false,"prerelease":false,"assets":[{"name":"Card-Envelope-Builder-0.8.0-macOS.zip","state":"uploaded","size":$size,"digest":"sha256:$hash","browser_download_url":"https://github.com/iandorsey00/card-envelope-builder/releases/download/v0.8.0/Card-Envelope-Builder-0.8.0-macOS.zip"}]}
JSON
[[ $(release_metadata "$scratch/metadata.json") == "0.8.0 $size $hash 0 -" ]]
(
    download() {
        if [[ $1 == https://api.github.com/* ]]; then /bin/cp "$scratch/metadata.json" "$3"; return; fi
        printf '%s' 'partial' > "$3"
        return 18
    }
    must_fail stage_release "$scratch/success" ""
)
(
    download() {
        if [[ $1 == https://api.github.com/* ]]; then /bin/cp "$scratch/metadata.json" "$3"; return; fi
        /usr/bin/ditto "$zip" "$3"
        printf 'X' | /bin/dd of="$3" bs=1 seek=0 conv=notrunc 2>/dev/null
    }
    must_fail stage_release "$scratch/success" ""
)
(
    rename_bundle() { return 1; }
    must_fail install_bundle "$new" "$app" "$scratch/state"
)
(
    # Exercise rollback when final verification fails after the atomic exchange.
    verify_bundle() { [[ $1 != "$app" || $2 != 0.8.0 ]]; }
    must_fail install_bundle "$new" "$app" "$scratch/state"
)
[[ $(plist_value "$new" CFBundleShortVersionString) == 0.8.0 ]]
install_bundle "$new" "$app" "$scratch/state"
[[ $(plist_value "$app" CFBundleShortVersionString) == 0.8.0 ]]
backup=$(/usr/bin/find "$scratch/state" -type d -name "$app_name" -print -quit)
[[ $(plist_value "$backup" CFBundleShortVersionString) == 0.7.0 ]]
/bin/bash "$root/update-app.sh" --app "$app" --rollback "$backup"
[[ $(plist_value "$app" CFBundleShortVersionString) == 0.7.0 ]]
/usr/bin/diff -r "$scratch/local-original" "$scratch/local"
printf '%s\n' 'Updater tests passed: download failure, checksum mismatch, bad archive, failed install, atomic rollback, and local data preservation.'
