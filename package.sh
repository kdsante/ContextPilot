#!/bin/sh
# Package a clean universal build for local review. No uploads or notarization.
set -eu
cd "$(dirname "$0")"
umask 022
app=build/ContextPilot.app
out=build/ContextPilot-0.1.0-preview-universal.dmg
if [ ! -d "$app" ] || [ -e "$out" ] || [ -L "$out" ]; then
    printf '%s\n' 'Start with a fresh universal build. No existing image was changed.' >&2
    exit 1
fi
/usr/bin/codesign --verify --deep --strict --all-architectures "$app"
for cpu in arm64 x86_64; do
    /usr/bin/lipo "$app/Contents/MacOS/ContextPilot" -verify_arch "$cpu"
done
stage=$(/usr/bin/mktemp -d "$PWD/build/.image.XXXXXXXX")
/usr/bin/ditto --norsrc --noextattr --noacl "$app" "$stage/ContextPilot.app"
/bin/ln -s /Applications "$stage/Applications"
/bin/cp -X docs/Install.txt "$stage/Read Me - 安装说明.txt"
/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -volname ContextPilot \
    -noanyowners -nospotlight -srcfolder "$stage" "$out"
/usr/bin/hdiutil verify -quiet "$out"
(cd build && /usr/bin/shasum -a 256 "${out##*/}")
# The staging directory stays private inside the ignored build directory.
