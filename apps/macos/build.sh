#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
version=$(awk -F'"' '/^version = / {print $2; exit}' Cargo.toml)
if [[ -z "${ICTL_BIN:-}" ]]; then
    cargo build --release --locked -p iphone-control
    ICTL_BIN=target/release/iphone-control
fi
[[ "$("$ICTL_BIN" --version)" == "iphone-control $version" ]] || { echo "Expected iphone-control $version" >&2; exit 1; }
mkdir -p target/macos
stage=$(mktemp -d "$PWD/target/macos/build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/iPhone Control.app"
contents="$app/Contents"
mkdir -p "$contents"/{MacOS,Helpers,Resources}
install -m755 "$ICTL_BIN" "$contents/Helpers/iphone-control"
cp LICENSE THIRD_PARTY.md apps/macos/Desktop.js "$contents/Resources/"
sed "s/@VERSION@/$version/g" apps/macos/Info.plist > "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
mkdir "$stage/App.iconset"
for n in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        sips -z $((n*scale)) $((n*scale)) landing/assets/icon-192.png --out "$stage/App.iconset/icon_${n}x${n}${suffix}.png" >/dev/null
    done
done
iconutil -c icns "$stage/App.iconset" -o "$contents/Resources/App.icns"
xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -O apps/macos/*.swift -o "$contents/MacOS/iPhoneControl"
codesign --force -s - "$contents/Helpers/iphone-control"
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "target/macos/iPhone Control.app"
codesign --verify --deep --strict "target/macos/iPhone Control.app"
echo "$PWD/target/macos/iPhone Control.app"
