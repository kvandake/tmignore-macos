#!/bin/zsh
set -eu
cd "${0:A:h}"
app=.build/TMIgnore.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/TMIgnore.iconset
swift -module-cache-path .build/modules Tools/Icon.swift .build/TMIgnore.iconset
iconutil -c icns .build/TMIgnore.iconset -o "$app/Contents/Resources/TMIgnore.icns"
cp Resources/Info.plist.in "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" dev.puskai.tmignore.plist.in
swiftc -module-cache-path .build/modules -O -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/TMIgnore"
codesign --force --options runtime --timestamp=none --sign "${SIGN_ID:--}" "$app"
codesign --verify --strict --verbose "$app"
"$app/Contents/MacOS/TMIgnore" --help
