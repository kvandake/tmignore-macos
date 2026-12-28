#!/bin/zsh
set -eu
cd "${0:A:h}"
app=.build/TMIgnore.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/TMIgnore.iconset
swift -module-cache-path .build/modules Tools/Icon.swift .build/TMIgnore.iconset
iconutil -c icns .build/TMIgnore.iconset -o "$app/Contents/Resources/TMIgnore.icns"
cp .tmignore "$app/Contents/Resources/Default.tmignore"
cp Resources/Info.plist.in "$app/Contents/Info.plist"
agent=dev.puskai.tmignore.daily.plist
mkdir -p "$app/Contents/Library/LaunchAgents"
cp "Resources/$agent" "$app/Contents/Library/LaunchAgents/$agent"
plutil -lint "$app/Contents/Info.plist" "$app/Contents/Library/LaunchAgents/$agent"
binary="$app/Contents/MacOS/TMIgnore"
compile_app() {
  swiftc -module-cache-path .build/modules -O -target "$1-apple-macosx14.0" Sources/*.swift -o "$2"
}
if [[ "${1:-}" == --universal ]]; then
  compile_app arm64 .build/TMIgnore-arm64
  compile_app x86_64 .build/TMIgnore-x86_64
  lipo -create .build/TMIgnore-{arm64,x86_64} -output "$binary"
else
  compile_app "$(uname -m)" "$binary"
fi
timestamp=--timestamp=none
if [[ -n "${SIGN_ID:-}" && "$SIGN_ID" != "-" ]]; then timestamp=--timestamp; fi
codesign --force --options runtime "$timestamp" --sign "${SIGN_ID:--}" "$app"
codesign --verify --strict --verbose "$app"
"$app/Contents/MacOS/TMIgnore" --help
