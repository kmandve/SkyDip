#!/bin/bash
# Local source build. No MiniSkydive registration, app launch or TCC changes.
set -euo pipefail
umask 077
fail() { printf 'SkyDip: %s\n' "$*" >&2; exit 1; }
usage() {
    echo 'Usage: app/scripts/skydip-build.sh [--install|--install-verified SHA256|--rollback|--remove]'
    echo 'The default creates app/build/SkyDip.app. Other modes target ~/Applications.'
}
mode=${1:-build}
if [[ "$mode" == --install-verified ]]; then
    [[ $# -eq 2 && "$2" =~ ^[[:xdigit:]]{64}$ ]] || { usage >&2; exit 2; }
    expected=$(printf '%s' "$2" | tr 'A-F' 'a-f')
elif [[ $# -gt 1 ]]; then
    usage >&2; exit 2
fi
root=$(cd "$(dirname "$0")/../.." && pwd -P)
case "$mode" in
    build) out="$root/app/build" ;;
    --install|--install-verified|--rollback|--remove) out="$HOME/Applications" ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail "Use a native arm64 macOS shell."
[[ "$HOME" == /* && "$HOME" != / && $EUID != 0 ]] || fail "Run as the signed-in user."
support="$HOME/Library/Application Support/SkyDip"
if [[ -n "${SKYDIP_WHEELHOUSE:-}" && "$SKYDIP_WHEELHOUSE" != /* ]]; then
    SKYDIP_WHEELHOUSE="$PWD/$SKYDIP_WHEELHOUSE"
fi
runtime="$support/Runtime"
target="$out/SkyDip.app"
prior="$out/.SkyDip.previous"
identifier=io.github.kmandve.SkyDip

# Only manage bundles signed and marked by this local build process.
check_app() {
    [[ ! -L "$1" ]] || fail "Refusing a symbolic link at $1"
    [[ -e "$1" ]] || return 0
    [[ -d "$1" && -O "$1" && -f "$1/Contents/Resources/SkyDip.local" &&
       $(< "$1/Contents/Resources/SkyDip.local") == "$identifier" &&
       $(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist") == "$identifier" ]] ||
        fail "An unrelated item exists at $1. Move it aside first."
    codesign --verify --strict "$1" || fail "Existing app failed verification at $1"
}

# The service entry point expects this exact venv location. Never relocate it
# or mutate an existing environment inherited from another installation.
prepare_runtime() {
    if [[ ! -e "$runtime" ]]; then
        local python="" candidate
        for candidate in "${SKYDIP_PYTHON:-}" python3.11 python3.12 python3.13 python3.14 python3; do
            [[ -n "$candidate" ]] || continue
            if command -v "$candidate" >/dev/null &&
                "$candidate" -I -c 'import platform,sys; sys.exit(not (sys.version_info >= (3,11) and platform.machine()=="arm64"))'; then
                python=$candidate
                break
            fi
            [[ -z "${SKYDIP_PYTHON:-}" ]] || break
        done
        [[ -n "$python" ]] || fail "Set SKYDIP_PYTHON to a native arm64 Python 3.11 or later."
        mkdir "$runtime"
        creating=1
        "$python" -I -m venv "$runtime"
        local -a install
        install=(-I -m pip --isolated --disable-pip-version-check --no-input install --only-binary=:all: --require-hashes)
        if [[ -n "${SKYDIP_WHEELHOUSE:-}" ]]; then
            [[ -d "$SKYDIP_WHEELHOUSE" && ! -L "$SKYDIP_WHEELHOUSE" ]] || fail "Choose a local wheelhouse directory."
            install+=(--no-index --no-cache-dir --find-links "$SKYDIP_WHEELHOUSE")
        fi
        "$runtime/bin/python" "${install[@]}" -r "$root/app/scripts/skydip-runtime.txt"
        printf '%s\n' "$identifier" > "$runtime/.skydip-local"
    fi
    [[ -O "$runtime" && -x "$runtime/bin/python" && -f "$runtime/.skydip-local" &&
       $(< "$runtime/.skydip-local") == "$identifier" ]] || fail "Unrecognized Runtime. Move it aside before rebuilding."
    "$runtime/bin/python" -I -B - "$app/Contents/Resources/runtime" "$runtime" <<'PY'
import platform, sys
from pathlib import Path
from importlib.metadata import version
if Path(sys.prefix).resolve() != Path(sys.argv[2]).resolve() or sys.version_info < (3, 11) or platform.machine() != "arm64":
    raise SystemExit("The SkyDip environment needs a native arm64 Python 3.11+.")
sys.path.insert(0, sys.argv[1])
import h2
from skydive_agent.skydip import server, providers, workflows
print("Runtime ready:", sys.version.split()[0], "httpx", version("httpx"), "websockets", version("websockets"))
PY
    creating=0
}

[[ ! -L "$out" && ! -L "$support" && ! -L "$runtime" ]] || fail "Use ordinary directories for the app and runtime."
if [[ "$mode" == build || "$mode" == --install || "$mode" == --install-verified ]]; then
    mkdir -p "$out" "$support"
fi
[[ -d "$out" && -O "$out" && -d "$support" && -O "$support" ]] || fail "No user-owned installation found."
mkdir "$support/.build-lock" 2>/dev/null || fail "Another build is active. Check $support/.build-lock"
stage=""
creating=0
cleanup() {
    local result=$?
    if [[ -n "$stage" && -d "$stage" ]]; then
        # Restore moved items on failure, including an interrupted swap.
        if [[ -e "$stage/current" && ! -e "$target" ]]; then mv "$stage/current" "$target"; fi
        if [[ -e "$stage/older" && ! -e "$prior" ]]; then mv "$stage/older" "$prior"; fi
        if [[ -e "$stage/current" ]]; then
            echo "A prior build remains in $stage/current" >&2
        else
            rm -rf "$stage"
        fi
    fi
    if [[ $creating == 1 && ! -L "$runtime" ]]; then rm -rf "$runtime"; fi
    rmdir "$support/.build-lock"
    exit "$result"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
check_app "$target"
check_app "$prior"
stage=$(mktemp -d "$out/.SkyDip-build.XXXXXXXX")
case "$mode" in
    --rollback)
        [[ -d "$prior" ]] || fail "No local backup to restore."
        if [[ -e "$target" ]]; then mv "$target" "$stage/current"; fi
        mv "$prior" "$target"
        if [[ -e "$stage/current" ]]; then mv "$stage/current" "$prior"; fi
        echo "Restored $target"
        exit 0 ;;
    --remove)
        [[ -d "$target" ]] || fail "No installed app to remove."
        if [[ -e "$prior" ]]; then mv "$prior" "$stage/older"; fi
        mv "$target" "$prior"
        echo "Moved to $prior. Use --rollback to restore. Local data and Runtime are unchanged."
        exit 0 ;;
esac

# Install a pretested ad hoc signature intact. Verify both before and after
# staging, before changing the current installation or its rollback.
verify_local() {
    local bundle="$1" binary="$1/Contents/MacOS/SkyDip" found
    [[ -d "$bundle" && ! -L "$bundle" && -O "$bundle" && -f "$binary" && -x "$binary" ]] ||
        fail "Build SkyDip locally and test it before installing."
    found=$(find "$bundle" -type l -print)
    [[ -z "$found" ]] || fail "Unexpected link in the local build."
    [[ "$(shasum -a 256 "$binary" | cut -d ' ' -f1)" == "$expected" ]] ||
        fail "The local build differs from the tested executable. Installation stopped."
    check_app "$bundle"
    codesign --verify --deep --strict "$bundle"
    codesign --verify --strict "$binary"
    lipo "$binary" -verify_arch arm64
}

app="$stage/SkyDip.app"
if [[ "$mode" == --install-verified ]]; then
    source_app="$root/app/build/SkyDip.app"
    verify_local "$source_app"
    ditto "$source_app" "$app"
    verify_local "$app"
    prepare_runtime
else
    if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
        export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    fi
    cd "$root/app"
    xcrun swift build -c release --arch arm64 --product SkyDip
    bin=$(xcrun swift build -c release --arch arm64 --show-bin-path)
    lipo "$bin/SkyDip" -verify_arch arm64
    res="$app/Contents/Resources"
    pkg="$res/runtime/skydive_agent"
    mkdir -p "$app/Contents/MacOS" "$pkg/skydip"
    install -m 755 "$bin/SkyDip" "$app/Contents/MacOS/SkyDip"
    cp Resources/SkyDip-Info.plist "$app/Contents/Info.plist"
    plutil -lint "$app/Contents/Info.plist"
    cp "$root/LICENSE" "$res/LICENSE"
    cp "$root/examples/skydip/Sales.xlsx" "$res/Sales.xlsx"
    cp "$root/scripts/skydip_service.py" "$res/runtime/"
    cp "$root/scripts/skydip_voice.py" "$res/runtime/"
    cp "$root/src/skydive_agent/__init__.py" "$pkg/"
    cp "$root"/src/skydive_agent/skydip/*.py "$pkg/skydip/"
    printf '%s\n' "$identifier" > "$res/SkyDip.local"
    xcrun swift "$root/app/scripts/skydip_icon.swift" "$stage/AppIcon.iconset"
    iconutil -c icns "$stage/AppIcon.iconset" -o "$res/AppIcon.icns"
    prepare_runtime

    # Re-sign the SwiftPM executable in its final bundle layout and verify both.
    codesign --force --sign - --timestamp=none --identifier "$identifier" "$app/Contents/MacOS/SkyDip"
    codesign --verify --strict "$app/Contents/MacOS/SkyDip"
    codesign --force --sign - --timestamp=none --identifier "$identifier" "$app"
fi
check_app "$app"

if [[ -e "$target" ]]; then
    if [[ -e "$prior" ]]; then mv "$prior" "$stage/older"; fi
    mv "$target" "$stage/current"
fi
mv "$app" "$target"
if [[ -e "$stage/current" ]]; then mv "$stage/current" "$prior"; fi
echo "Ready at $target"
