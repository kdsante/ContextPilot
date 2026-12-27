#!/bin/sh
set -eu
cd "$(dirname "$0")"
bundle=build/ContextPilot.app
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Info.plist "$bundle/Contents/"
cp projects.py titles.py progress.py assistant.py monitor.py "$bundle/Contents/Resources/"
swiftc Panel.swift -o "$bundle/Contents/MacOS/ContextPilot"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
