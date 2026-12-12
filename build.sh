#!/bin/bash
# 本地构建，不使用第三方依赖，不写 SSH 配置。
set -euo pipefail
umask 022
cd "$(dirname "$0")"
out=${1:-"$PWD/build/ServerLens.app"}
if [[ "$out" != *.app || -e "$out" || -L "$out" ]]; then
  echo "请选择尚不存在的 .app 输出路径，已有文件不会被覆盖。" >&2
  exit 1
fi
work=$(mktemp -d /private/tmp/serverlens-build.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
app="$work/ServerLens.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset" "$(dirname "$out")"
python3 -B Tools/embed.py "$work/Embedded.swift"
cp Tools/Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
plutil -lint "$app/Contents/Info.plist"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Tools/Icon.swift -o "$work/icon"
"$work/icon" "$work/AppIcon.iconset"
iconutil --convert icns --output "$app/Contents/Resources/AppIcon.icns" "$work/AppIcon.iconset"
build_target() {
  swiftc -swift-version 5 -parse-as-library -target "$1-apple-macosx14.0" -whole-module-optimization -O \
    -file-prefix-map "$PWD"=. -file-prefix-map "$work"=. Sources/*.swift "$work/Embedded.swift" -o "$2"
}
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
  build_target arm64 "$work/arm64"
  build_target x86_64 "$work/x86_64"
  lipo -create "$work/arm64" "$work/x86_64" -output "$app/Contents/MacOS/ServerLens"
else
  build_target "$(uname -m)" "$app/Contents/MacOS/ServerLens"
fi
codesign -s - --options runtime --timestamp=none "$app"
codesign --verify --strict --verbose=1 "$app"
ditto "$app" "$out"
codesign --verify --strict --verbose=1 "$out"
echo "已完成本地构建 $out"
