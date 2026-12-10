#!/bin/bash
# Opt-in, AC-powered, unlocked Mac with Codex and at least two other GUI apps running.
set -euo pipefail
umask 077
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$here/../../.."
source scripts/lib/local_cleanup.sh
wattson_cleanup_init
mkdir -p .build/coffee-probe.noindex
work="$(mktemp -d "$PWD/.build/coffee-probe.noindex/run.XXXXXX")"
wattson_cleanup_add_dir "$work"
id="com.leoarrow.wattson.coffeeprobe.$(/usr/bin/uuidgen | tr '[:upper:]' '[:lower:]')"
# Compile one consistent snapshot even when another developer is iterating on the UI.
for dir in Core Popover MenuBar; do
    mkdir "$work/$dir"
    cp "$dir"/*.swift "$work/$dir/"
done
(cd "$work" && /usr/bin/shasum -a 256 Core/Coffee*.swift Popover/Coffee*.swift)
wattson_run_timeout 300 xcrun swiftc -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -target "$(uname -m)-apple-macosx12.0" -O -j 4 -D DEBUG -swift-version 5 \
    "$work"/Core/*.swift "$work"/MenuBar/*.swift "$work"/Popover/*.swift "$here/main.swift" \
    -framework AppKit -framework CoreGraphics -framework IOKit -o "$work/probe"
for name in WattsonProbe CoffeeFixture; do
    app="$work/$name.app"
    # The registered main application must match even with an uppercase extension.
    if [[ "$name" == CoffeeFixture ]]; then app="$work/CoffeeFixture.APP"; fi
    bundle="$id.$name"
    wattson_cleanup_add_app "$app"
    wattson_cleanup_add_executable "$app/Contents/MacOS/$name"
    wattson_cleanup_add_defaults "$bundle"
    wattson_cleanup_add_container "$bundle"
    mkdir -p "$app/Contents/MacOS"
    cp "$work/probe" "$app/Contents/MacOS/$name"
    cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
    wattson_run_timeout 15 codesign -f -s - --entitlements BatteryPowerApp.entitlements "$app"
    wattson_run_timeout 15 codesign --verify --deep --strict "$app"
done
wattson_run_timeout 60 /usr/bin/env -u CFFIXED_USER_HOME /usr/bin/python3 "$here/verify.py" \
    "$work/WattsonProbe.app/Contents/MacOS/WattsonProbe" \
    "$work/CoffeeFixture.APP/Contents/MacOS/CoffeeFixture" "$id.CoffeeFixture"
