#!/bin/bash
set -euo pipefail
umask 077

repo=iandorsey00/card-envelope-builder
bundle_id=local.card-envelope-builder
app_name='Card & Envelope Builder.app'
binary_name=card-envelope-builder
max_archive_bytes=104857600

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

plist_value() {
    /usr/libexec/PlistBuddy -c "Print $2" "$1/Contents/Info.plist"
}

version_number() {
    local version=$1 a b c
    [[ $version =~ ^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})(\.(0|[1-9][0-9]{0,4}))?$ ]] || return 1
    a=${BASH_REMATCH[1]}
    b=${BASH_REMATCH[2]}
    c=${BASH_REMATCH[4]:-0}
    printf '%s\n' "$((a * 10000000000 + b * 100000 + c))"
}

architecture() {
    /usr/bin/file -b "$1/Contents/MacOS/$binary_name"
}

host_architecture() {
    if [[ $(/usr/sbin/sysctl -in hw.optional.arm64 2>/dev/null) == 1 ]]; then
        printf '%s\n' arm64
    else
        /usr/bin/uname -m
    fi
}

verify_bundle() {
    local bundle=$1 expected=$2 required_arch=$3 version contents
    [[ -d $bundle && ! -L $bundle && -f $bundle/Contents/Info.plist && -x $bundle/Contents/MacOS/$binary_name ]] || return 1
    [[ $(plist_value "$bundle" CFBundleIdentifier) == "$bundle_id" ]] || return 1
    [[ $(plist_value "$bundle" CFBundleExecutable) == "$binary_name" ]] || return 1
    version=$(plist_value "$bundle" CFBundleShortVersionString) || return 1
    version_number "$version" >/dev/null || return 1
    [[ -z $expected || $version == "$expected" ]] || return 1
    contents=$(architecture "$bundle") || return 1
    [[ $contents == *Mach-O* && ( -z $required_arch || $contents == *"$required_arch"* ) ]] || return 1
    /usr/bin/codesign --verify --deep --strict --all-architectures "$bundle"
}

release_metadata() {
    /usr/bin/osascript -l JavaScript - "$1" <<'JXA'
ObjC.import("Foundation");
function run(args) {
    const data = $.NSData.dataWithContentsOfFile($(args[0]));
    const release = JSON.parse(ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding)));
    if (!release || release.draft !== false || release.prerelease !== false ||
        typeof release.tag_name !== "string" || !/^v(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})\.(0|[1-9]\d{0,4})$/.test(release.tag_name)) {
        throw Error("The official repository did not return a stable release.");
    }
    const version = release.tag_name.slice(1);
    const assets = Array.isArray(release.assets) ? release.assets : [];
    const base = "https://github.com/iandorsey00/card-envelope-builder/releases/download/" + release.tag_name + "/";
    const name = "Card-Envelope-Builder-" + version + "-macOS.zip";
    function asset(name, limit) {
        const matches = assets.filter(a => a.name === name);
        if (matches.length === 0) return null;
        const a = matches[0];
        if (matches.length !== 1 || a.state !== "uploaded" || a.browser_download_url !== base + name ||
            !Number.isInteger(a.size) || a.size <= 0 || a.size > limit) {
            throw Error("The official release has invalid asset metadata.");
        }
        return a;
    }
    const zip = asset(name, 104857600);
    if (!zip) throw Error("The official release has no macOS package.");
    const manifest = asset("SHA256SUMS.txt", 32768);
    const digest = /^sha256:[0-9a-f]{64}$/.test(zip.digest || "") ? zip.digest.slice(7) : "-";
    const manifestDigest = manifest && /^sha256:[0-9a-f]{64}$/.test(manifest.digest || "") ? manifest.digest.slice(7) : "-";
    if (!manifest && digest === "-") throw Error("The official release has no published SHA-256 checksum.");
    return [version, zip.size, digest, manifest ? manifest.size : 0, manifestDigest].join(" ");
}
JXA
}

download() {
    /usr/bin/curl --proto '=https' --proto-redir '=https' --location --fail --silent --show-error \
        --connect-timeout 15 --max-time 180 --max-filesize "$2" \
        --header 'Accept: application/vnd.github+json' "$1" --output "$3"
}

digest_of() {
    /usr/bin/shasum -a 256 "$1" | /usr/bin/awk '{print $1}'
}

check_archive() {
    local zip=$1 manifest=$2 entry
    /usr/bin/unzip -tqq "$zip" || return 1
    /usr/bin/unzip -Z -1 "$zip" > "$manifest" || return 1
    [[ -z $(LC_ALL=C /usr/bin/sort "$manifest" | /usr/bin/uniq -d) ]] || return 1
    while IFS= read -r entry; do
        case "$entry" in
            "$app_name/"*|"Pine and Finch.cardenv") ;;
            *) return 1 ;;
        esac
        [[ $entry != *'//'*
           && "/$entry/" != *'/../'* && "/$entry/" != *'/./'*
           && ! $entry =~ [[:cntrl:]] && $entry != *'\'* ]] || return 1
    done < "$manifest"
    /usr/bin/unzip -Z -l "$zip" | /usr/bin/awk 'substr($1,1,1) == "l" && length($1)==10 { bad=1 } END { exit bad }'
}

stage_release() {
    local stage=$1 requested_tag=$2 api metadata size api_hash sums_size sums_hash version base name expected
    api="https://api.github.com/repos/$repo/releases/latest"
    if [[ -n $requested_tag ]]; then api="https://api.github.com/repos/$repo/releases/tags/$requested_tag"; fi
    download "$api" 1048576 "$stage/release.json" || fail "Couldn’t check the official GitHub releases."
    metadata=$(release_metadata "$stage/release.json") || fail "The official release metadata could not be verified."
    read -r version size api_hash sums_size sums_hash <<< "$metadata"
    version_number "$version" >/dev/null || fail "The release version is invalid."
    [[ -z $requested_tag || v$version == "$requested_tag" ]] || fail "The release version changed."
    if [[ -n $installed && $(version_number "$version") -le $(version_number "$installed") ]]; then
        printf 'Card & Envelope Builder %s is already up to date.\n' "$installed"
        return 0
    fi
    base="https://github.com/$repo/releases/download/v$version"
    name="Card-Envelope-Builder-$version-macOS.zip"
    expected=$api_hash
    if [[ $sums_size != 0 ]]; then
        download "$base/SHA256SUMS.txt" "$sums_size" "$stage/SHA256SUMS.txt" || fail "The release checksums could not be downloaded."
        [[ $(/usr/bin/stat -f %z "$stage/SHA256SUMS.txt") == "$sums_size" ]] || fail "The checksum download is incomplete."
        [[ $sums_hash == - || $(digest_of "$stage/SHA256SUMS.txt") == "$sums_hash" ]] || fail "The checksum file does not match GitHub’s digest."
        expected=$(/usr/bin/awk -v file="$name" '$2==file || $2=="*"file { n++; h=$1 } END { if(n==1) print h; else exit 1 }' "$stage/SHA256SUMS.txt") ||
            fail "The release has no unique checksum for this package."
        [[ $api_hash == - || $expected == "$api_hash" ]] || fail "The release checksum does not match GitHub’s digest."
    fi
    [[ $expected =~ ^[a-f0-9]{64}$ ]] || fail "The release checksum is invalid."
    download "$base/$name" "$size" "$stage/package.zip" || fail "The update download did not finish."
    [[ $(/usr/bin/stat -f %z "$stage/package.zip") == "$size" ]] || fail "The update download is incomplete."
    [[ $(digest_of "$stage/package.zip") == "$expected" ]] || fail "The update does not match the published checksum."
    stage_archive "$stage/package.zip" "$stage" "$version"
}

stage_archive() {
    local zip=$1 stage=$2 version=$3
    check_archive "$zip" "$stage/entries" || fail "The update ZIP is invalid."
    /bin/mkdir "$stage/unpacked"
    /usr/bin/ditto -x -k "$zip" "$stage/unpacked" || fail "The update ZIP could not be unpacked."
    [[ -z $(/usr/bin/find "$stage/unpacked" -type l -print -quit) ]] || fail "The update includes an unexpected symbolic link."
    candidate="$stage/unpacked/$app_name"
    verify_bundle "$candidate" "$version" "$host_arch" || fail "The staged app failed identity, version, architecture, or code-integrity verification."
}

stage_checkout() {
    local checkout=$1 stage=$2 root remote version
    root=$(/usr/bin/git -C "$checkout" rev-parse --show-toplevel) || fail "Choose a Card & Envelope Builder Git checkout."
    remote=$(/usr/bin/git -C "$root" remote get-url origin)
    case "$remote" in
        "https://github.com/$repo"|"https://github.com/$repo.git"|"git@github.com:$repo.git") ;;
        *) fail "Choose a checkout of the official repository." ;;
    esac
    [[ -z $(/usr/bin/git -C "$root" status --porcelain --untracked-files=normal) ]] || fail "Commit or move checkout changes before building."
    /usr/bin/git -C "$root" pull --ff-only || fail "The checkout could not be updated by fast-forward."
    [[ -z $(/usr/bin/git -C "$root" status --porcelain --untracked-files=normal) ]] || fail "The checkout is not clean."
    candidate="$stage/$app_name"
    /usr/bin/env -u CARD_ENVELOPE_BINARY "$root/card-envelope-builder/build-app.sh" "$candidate" || fail "The local app build failed."
    version=$(plist_value "$candidate" CFBundleShortVersionString)
    verify_bundle "$candidate" "$version" "$host_arch" || fail "The built app failed verification."
    if [[ -n $installed && $(version_number "$version") -le $(version_number "$installed") ]]; then
        candidate=""
        printf 'Card & Envelope Builder %s is already up to date.\n' "$installed"
    fi
}

rename_bundle() {
    /usr/bin/osascript -l JavaScript - "$1" "$2" "$3" <<'JXA' >/dev/null
ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]]);
function run(args) {
    const result = $.renamex_np(args[0], args[1], args[2] === "swap" ? 2 : 4);
    if (result !== 0) throw Error("macOS could not atomically replace the application.");
}
JXA
}

install_bundle() {
    local staged=$1 target=$2 storage=$3 version backup_dir previous
    version=$(plist_value "$staged" CFBundleShortVersionString)
    if [[ -d $target ]]; then
        previous=$(plist_value "$target" CFBundleShortVersionString)
        backup_dir=$(/usr/bin/mktemp -d "$storage/rollback-$previous.XXXXXXXX")
        /usr/bin/ditto "$target" "$backup_dir/$app_name" || fail "Couldn’t make the rollback copy. The installed app is untouched."
        verify_bundle "$backup_dir/$app_name" "$previous" "" || fail "The rollback copy failed verification. The installed app is untouched."
        rename_bundle "$staged" "$target" swap || fail "Couldn’t replace the app. The installed app is untouched."
        if ! verify_bundle "$target" "$version" "$host_arch"; then
            if rename_bundle "$staged" "$target" swap; then
                fail "The installed update failed verification. The previous app was restored."
            fi
            fail "The installed update failed verification. The previous app is in $backup_dir."
        fi
        printf 'Rollback copy: %s\n' "$backup_dir/$app_name"
    else
        rename_bundle "$staged" "$target" install || fail "Couldn’t install the app at the requested location."
    fi
    printf 'Installed Card & Envelope Builder %s (%s).\n' "$version" "$host_arch"
}

wait_for_app() {
    local pid=$1 seconds=0
    if [[ -n $pid ]]; then
        while /bin/kill -0 "$pid" 2>/dev/null; do
            ((seconds < 120)) || fail "The app is still open. The update was cancelled."
            /bin/sleep 1
            seconds=$((seconds + 1))
        done
    fi
    if /usr/bin/pgrep -u "$(/usr/bin/id -u)" -f '/Contents/MacOS/card-envelope-builder([[:space:]]|$)' >/dev/null; then
        fail "Quit Card & Envelope Builder before installing the update."
    fi
}

show_update_failure() {
    /usr/bin/osascript -e 'display alert "Card & Envelope Builder update failed" message "The update could not be installed. The updater log and rollback copy are in the hidden .card-envelope-builder-updates folder next to the app." as warning' >/dev/null 2>&1 || true
}

cleanup() {
    local status=$?
    trap - EXIT
    if [[ -n $stage ]]; then /bin/rm -rf -- "$stage"; fi
    if [[ -n $lock ]]; then /bin/rmdir "$lock" 2>/dev/null || true; fi
    if [[ -n $disposable ]]; then /bin/rm -f -- "$disposable"; fi
    if [[ $relaunch == yes && $status != 0 ]]; then
        if [[ -n $wait_pid ]] && ! /bin/kill -0 "$wait_pid" 2>/dev/null && [[ -d $app ]]; then
            /usr/bin/open "$app" || true
        fi
        show_update_failure
    fi
    exit "$status"
}

main() {
    local build_checkout="" rollback="" requested_tag="" storage parent
    local app="" wait_pid="" relaunch=no disposable="" stage="" lock="" candidate="" installed="" host_arch
    [[ $(/usr/bin/uname -s) == Darwin ]] || fail "This updater requires macOS."
    while (($#)); do
        case "$1" in
            --app|--build-from|--rollback|--release|--wait-pid)
                (($# >= 2)) || fail "Missing value for $1."
                case "$1" in
                    --app) app=$2 ;;
                    --build-from) build_checkout=$2 ;;
                    --rollback) rollback=$2 ;;
                    --release) requested_tag=$2 ;;
                    --wait-pid) wait_pid=$2 ;;
                esac
                shift 2 ;;
            --relaunch) relaunch=yes; shift ;;
            --temporary-helper)
                [[ $(/usr/bin/basename "$0") =~ ^card-envelope-update-[A-Fa-f0-9-]{36}\.sh$ ]] ||
                    fail "The helper is not a temporary updater copy."
                disposable=$0
                shift ;;
            -h|--help)
                printf '%s\n' 'Usage: update-app.sh [--app /path/to/App.app] [--build-from /path/to/checkout | --rollback /path/to/rollback.app]'
                return 0 ;;
            *) fail "Unknown option: $1" ;;
        esac
    done
    [[ -z $wait_pid || $wait_pid =~ ^[1-9][0-9]*$ ]] || fail "Invalid application process."
    if [[ -n $requested_tag ]]; then
        [[ $requested_tag == v* && ${requested_tag#v} == *.*.* ]] && version_number "${requested_tag#v}" >/dev/null ||
            fail "Choose a valid stable release tag."
    fi
    [[ -z $build_checkout || ( -z $rollback && -z $requested_tag ) ]] || fail "Choose one update method."
    [[ -z $rollback || -z $requested_tag ]] || fail "Choose one update method."

    if [[ -z $app ]]; then
        app="$HOME/Applications/$app_name"
        if [[ ! -e $app && -e /Applications/$app_name ]]; then
            app="/Applications/$app_name"
        elif [[ ! -d $HOME/Applications ]]; then
            /bin/mkdir -p "$HOME/Applications"
        fi
    fi
    [[ $app == *.app && ! -L $app ]] || fail "Choose a real application bundle, without a symbolic link."
    parent=$(cd -- "$(dirname -- "$app")" && pwd -P) || fail "The application folder does not exist."
    app="$parent/$(basename -- "$app")"
    [[ -w $parent ]] || fail "Choose an application in a folder you can write to, such as ~/Applications."
    storage="$parent/.card-envelope-builder-updates"
    [[ ! -L $storage ]] || fail "The updater folder must not be a symbolic link."
    /bin/mkdir -p "$storage"
    if [[ $relaunch == yes ]]; then
        log=$(/usr/bin/mktemp "$storage/update-log.XXXXXXXX")
        exec >>"$log" 2>&1
    fi
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    if /bin/mkdir "$storage/install.lock" 2>/dev/null; then
        lock="$storage/install.lock"
    else
        fail "Another update is running or was interrupted. Check $storage/install.lock."
    fi
    stage=$(/usr/bin/mktemp -d "$storage/stage.XXXXXXXX")
    host_arch=$(host_architecture)
    if [[ -e $app ]]; then
        verify_bundle "$app" "" "" || fail "The installed bundle failed identity or code-integrity verification."
        installed=$(plist_value "$app" CFBundleShortVersionString)
        printf 'Installed version %s. %s\n' "$installed" "$(architecture "$app")"
    fi
    if [[ -n $rollback ]]; then
        verify_bundle "$rollback" "" "$host_arch" || fail "The rollback copy failed verification."
        candidate="$stage/$app_name"
        /usr/bin/ditto "$rollback" "$candidate"
        verify_bundle "$candidate" "" "$host_arch" || fail "The staged rollback failed verification."
    elif [[ -n $build_checkout ]]; then
        stage_checkout "$build_checkout" "$stage"
    else
        stage_release "$stage" "$requested_tag"
    fi
    if [[ -n $candidate ]]; then
        wait_for_app "$wait_pid"
        install_bundle "$candidate" "$app" "$storage"
    elif [[ $relaunch == yes ]]; then
        wait_for_app "$wait_pid"
    fi
    if [[ $relaunch == yes ]]; then /usr/bin/open "$app"; fi
    cleanup
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
