#!/bin/zsh
# ビルドして ~/Applications に入れる
#   ./build.sh           このMacに合わせて自動で選ぶ
#   ./build.sh silicon   Appleシリコン用
#   ./build.sh intel     Intel用
set -e
cd "${0:A:h}"

kind="$1"
if [[ -z "$kind" ]]; then
  if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]]; then kind=silicon; else kind=intel; fi
fi
case "$kind" in
  silicon) arch=arm64 ;;
  intel) arch=x86_64 ;;
  *) echo "使い方: ./build.sh [silicon|intel]" >&2; exit 1 ;;
esac

app="$HOME/Applications/ドコデヒラク.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -swift-version 5 -target "$arch-apple-macosx14.0" main.swift -o "$app/Contents/MacOS/Dokodehiraku"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
echo "$kind 用をビルドしました: $app"
