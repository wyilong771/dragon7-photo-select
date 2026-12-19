#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

arch="$(uname -m)"
case "$arch" in
  arm64|x86_64) ;;
  *) printf '不支持的本机构建架构：%s\n' "$arch" >&2; exit 1 ;;
esac

mkdir -p build/module-cache
staging="$(mktemp -d "$PWD/build/.package-XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Dragon7选片助手.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swiftc -swift-version 5 -O -target "$arch-apple-macos13.0" \
  -module-name Dragon7PhotoSelect -module-cache-path "$PWD/build/module-cache" \
  -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
  Sources/Core.swift Sources/SelectionModel.swift Sources/SelectionApp.swift \
  -o "$app/Contents/MacOS/Dragon7PhotoSelect"

swiftc -swift-version 5 -O -target "$arch-apple-macos13.0" \
  -module-cache-path "$PWD/build/module-cache" \
  -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." \
  Tools/MakeIcon.swift -o "$staging/MakeIcon"
"$staging/MakeIcon" "$staging/Dragon7PhotoSelect.iconset"
iconutil -c icns "$staging/Dragon7PhotoSelect.iconset" -o "$app/Contents/Resources/Dragon7PhotoSelect.icns"
cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"

codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
target="$PWD/build/Dragon7选片助手.app"
rm -rf "$target"
mv "$app" "$target"
printf '构建完成 (%s)：%s\n' "$arch" "$target"
