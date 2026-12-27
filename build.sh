#!/bin/sh
# Native by default. Use "sh build.sh universal" for both Mac architectures.
set -eu
cd "$(dirname "$0")"
umask 022
export COPYFILE_DISABLE=1
case "${1:-native}" in
  native) targets=$(/usr/bin/uname -m) ;;
  universal) targets="arm64 x86_64" ;;
  *) printf '%s\n' 'Usage: sh build.sh [universal]' >&2; exit 64 ;;
esac
if [ -e build/ContextPilot.app ] || [ -L build/ContextPilot.app ] || [ -L build ]; then
    printf '%s\n' 'Use a fresh build directory. No previous app was replaced.' >&2
    exit 1
fi
mkdir -p build
stage=$(/usr/bin/mktemp -d "$PWD/build/.stage.XXXXXXXX")
bundle="$stage/ContextPilot.app"
bin="$bundle/Contents/MacOS/ContextPilot"
res="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$res" "$stage/Icon.iconset"
/usr/bin/plutil -lint Info.plist
/bin/cp -X Info.plist "$bundle/Contents/"
/bin/cp -X projects.py titles.py progress.py assistant.py monitor.py LICENSE "$res/"
/usr/bin/swift artwork/Icon.swift "$stage/Icon.iconset"
/usr/bin/iconutil -c icns "$stage/Icon.iconset" -o "$res/ContextPilot.icns"
set --
for arch in $targets; do
    /usr/bin/swiftc -Osize -module-name ContextPilot \
        -target "$arch-apple-macosx14.0" -file-prefix-map "$PWD=." \
        -debug-prefix-map "$PWD=." Panel.swift -o "$stage/$arch"
    set -- "$@" "$stage/$arch"
done
if [ "$#" -eq 1 ]; then
    /bin/mv "$1" "$bin"
else
    /usr/bin/lipo -create "$@" -output "$bin"
fi
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --deep --strict --all-architectures "$bundle"
/usr/bin/lipo -archs "$bin"
/bin/mv "$bundle" build/
/bin/rm -f "$stage"/Icon.iconset/icon_*.png "$stage"/arm64 "$stage"/x86_64
/bin/rmdir "$stage/Icon.iconset" "$stage"
printf '%s\n' 'Built build/ContextPilot.app (ad hoc signature).'
