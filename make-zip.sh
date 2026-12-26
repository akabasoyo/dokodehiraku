#!/bin/zsh
# 配布用のzipを作る（Appleシリコン・Intel両対応）
#   ./make-zip.sh            ~/Downloads に置く
#   ./make-zip.sh <フォルダ>  指定したフォルダに置く
set -e
cd "${0:A:h}"
out="${1:-$HOME/Downloads}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
dir="$tmp/ドコデヒラク"; app="$dir/ドコデヒラク.app"
mkdir -p "$app/Contents/MacOS" "$dir/画像"
for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$a-apple-macosx14.0" main.swift -o "$tmp/$a"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$app/Contents/MacOS/Dokodehiraku"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
cp -X dist/README.txt "$dir/README.txt"
cp -X LICENSE "$dir/LICENSE.txt"
cp -X images/promo.png "$dir/画像/紹介.png"
cp -X images/in-use.png "$dir/画像/使用中.png"
cp -X images/picker.png "$dir/画像/一覧.png"
cp -X images/settings.png "$dir/画像/設定画面.png"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
ditto -c -k --norsrc --noextattr --keepParent "$dir" "$tmp/out.zip"
mv -f "$tmp/out.zip" "$out/Dokodehiraku-$version.zip"
echo "作成しました: $out/Dokodehiraku-$version.zip"
