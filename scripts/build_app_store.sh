#!/bin/bash
# Offline by default. Only --distribution creates a signed upload package.
set -euo pipefail
umask 022
export LC_ALL=C COPYFILE_DISABLE=1

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/lib/local_cleanup.sh"
STORE="$ROOT/Packaging/AppStore"
ICON="$ROOT/design/icon"
MODE="${1:---preview}"

fail() { echo "build_app_store.sh: $*" >&2; exit 1; }

if [[ $# -gt 1 || ( "$MODE" != --preview && "$MODE" != --distribution ) ]]; then
    echo "usage: $0 [--preview | --distribution]" >&2
    exit 2
fi
VERSION="$(cat "$ROOT/VERSION")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "invalid VERSION"
BUILD="${WATTSON_BUILD_NUMBER:-$VERSION}"
[[ "$BUILD" =~ ^[1-9][0-9]*(\.[0-9]+){0,2}$ ]] || fail "invalid WATTSON_BUILD_NUMBER"
IDENTITY="-"
if [[ "$MODE" == --distribution ]]; then
    : "${WATTSON_BUILD_NUMBER:?set a new App Store build number}"
    : "${WATTSON_STORE_APP_IDENTITY:?set the full Apple Distribution identity}"
    : "${WATTSON_STORE_INSTALLER_IDENTITY:?set the full Mac Installer Distribution identity}"
    IDENTITY="$WATTSON_STORE_APP_IDENTITY"
    OUTPUT="$ROOT/dist/Wattson-v$VERSION-$BUILD-app-store.pkg"
    [[ ! -e "$OUTPUT" && ! -L "$OUTPUT" ]] || fail "package already exists: $OUTPUT"
fi

wattson_cleanup_init
mkdir -p "$ROOT/.build/app-store.noindex"
WORK="$(mktemp -d "$ROOT/.build/app-store.noindex/run.XXXXXX")"
wattson_cleanup_add_dir "$WORK"
APP="$WORK/Wattson.app"
wattson_cleanup_add_app "$APP"
BIN="$APP/Contents/MacOS/Wattson"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES" "$WORK/icons"

if [[ "$MODE" == --distribution && -n "${WATTSON_STORE_PROFILE:-}" ]]; then
    PROFILE="$APP/Contents/embedded.provisionprofile"
    cp "$WATTSON_STORE_PROFILE" "$PROFILE"
    wattson_run_timeout 30 /usr/bin/security cms -D -i "$PROFILE" -o "$WORK/profile.plist"
fi
/usr/bin/python3 -B "$STORE/store_bundle.py" prepare "$MODE" "$WORK" "$VERSION" "$BUILD"

echo "Building Wattson $VERSION ($BUILD) for Mac App Store..."
for arch in arm64 x86_64; do
    wattson_run_timeout 600 /usr/bin/xcrun --sdk macosx swiftc \
        -target "$arch-apple-macosx12.0" -module-name Wattson -swift-version 5 \
        -O -whole-module-optimization -D WATTSON_APP_STORE \
        "$ROOT"/Core/*.swift "$ROOT"/MenuBar/*.swift "$ROOT"/Popover/*.swift "$ROOT/main.swift" \
        -framework AppKit -framework CoreGraphics -framework IOKit -framework StoreKit \
        -o "$WORK/Wattson-$arch"
done
wattson_run_timeout 30 /usr/bin/xcrun lipo -create "$WORK/Wattson-arm64" "$WORK/Wattson-x86_64" -output "$BIN"
wattson_run_timeout 120 /usr/bin/xcrun actool "$ICON/WattsonGlass.icon" \
    --compile "$WORK/icons" --platform macosx --target-device mac --minimum-deployment-target 12.0 \
    --app-icon WattsonGlass --standalone-icon-behavior all \
    --output-partial-info-plist "$WORK/icons/info.plist" --warnings --notices
cp "$WORK/icons/Assets.car" "$WORK/icons/WattsonGlass.icns" "$ICON/AppIcon.icns" "$RES/"
cp "$ICON/in-app-logo"/AppLogo{Color,ClearLight,ClearDark}.png "$RES/"
cp "$ICON/dock-logo"/AppDockLogo{Color,ClearLight,ClearDark}.png "$RES/"
wattson_run_timeout 30 /usr/bin/sips -s format png "$ICON/AppIcon.icns" --out "$RES/AppIconSettings.png" >/dev/null
cp "$STORE/PrivacyInfo.xcprivacy" "$RES/"
/usr/bin/plutil -lint "$APP/Contents/Info.plist" "$RES/PrivacyInfo.xcprivacy" >/dev/null
/usr/bin/xattr -cr "$APP"

wattson_run_timeout 120 /usr/bin/codesign --force --sign "$IDENTITY" --options runtime \
    --entitlements "$WORK/store.entitlements" "$APP"
/usr/bin/codesign --verify --deep --strict --all-architectures "$APP"
for arch in arm64 x86_64; do
    /usr/bin/xcrun lipo "$BIN" -verify_arch "$arch"
    /usr/bin/xcrun vtool -arch "$arch" -show-build "$BIN" > "$WORK/build-info"
    grep -Eq 'minos[[:space:]]+12\.0([[:space:]]|$)' "$WORK/build-info" || fail "wrong minimum OS for $arch"
    /usr/bin/codesign --display --architecture "$arch" --entitlements - --xml "$APP" > "$WORK/$arch.entitlements"
    /usr/bin/xcrun nm -arch "$arch" -u "$BIN" > "$WORK/imports"
    grep -Fq 'StoreKit' "$WORK/imports" || fail "missing StoreKit imports for $arch"
    if grep -E '(^|[[:space:]])_(proc_pidinfo|proc_pid_rusage|proc_listallpids|kill|IOConnectCallStructMethod|IOServiceOpen|connect|socket|OBJC_CLASS_\$_NSURLSession)$' "$WORK/imports"; then
        fail "excluded API imported by $arch"
    fi
done
if [[ "$MODE" == --distribution ]]; then
    /usr/bin/codesign --verify --all-architectures -R='anchor apple generic' "$APP"
    /usr/bin/codesign --display --verbose=4 --extract-certificates="$WORK/cert" "$APP" 2>"$WORK/signature"
    grep -Fxq "Authority=$IDENTITY" "$WORK/signature" || fail "unexpected Apple Distribution signature"
fi
/usr/bin/python3 -B "$STORE/store_bundle.py" verify "$MODE" "$WORK" "$VERSION" "$BUILD"
if [[ "$MODE" == --preview ]]; then
    echo "Verified ad-hoc App Store preview (arm64, x86_64, sandbox, resources, API checks). Cleaning up."
    exit 0
fi

PKG="$WORK/Wattson.pkg"
wattson_run_timeout 180 /usr/bin/productbuild --sign "$WATTSON_STORE_INSTALLER_IDENTITY" \
    --component "$APP" /Applications "$PKG"
/usr/sbin/pkgutil --check-signature "$PKG" > "$WORK/installer-signature"
LEAF="$(sed -nE 's/^[[:space:]]*1\. //p' "$WORK/installer-signature")"
[[ "$LEAF" == "$WATTSON_STORE_INSTALLER_IDENTITY" ]] || fail "unexpected installer signature"
wattson_run_timeout 120 /usr/sbin/pkgutil --expand-full "$PKG" "$WORK/expanded"
PAYLOADS=("$WORK"/expanded/*.pkg/Payload)
[[ ${#PAYLOADS[@]} == 1 && -d "${PAYLOADS[0]}/Wattson.app" ]] || fail "unexpected installer payload"
/usr/bin/diff -qr "$APP" "${PAYLOADS[0]}/Wattson.app"
/usr/bin/codesign --verify --deep --strict --all-architectures "${PAYLOADS[0]}/Wattson.app"
mkdir -p "$ROOT/dist"
# Publish verified bytes atomically. Concurrent builds cannot overwrite one another.
/bin/ln "$PKG" "$OUTPUT"
echo "Verified Mac App Store upload package: $OUTPUT"
if [[ -z "${WATTSON_STORE_PROFILE:-}" ]]; then
    echo "For TestFlight, rebuild with WATTSON_STORE_PROFILE set to a Mac App Store profile."
fi
