#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=ResolutionBar.app
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
xcrun swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    ResolutionBar.swift -o "$app/Contents/MacOS/ResolutionBar"
codesign --force --sign - "$app"
