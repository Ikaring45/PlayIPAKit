#!/bin/bash
set -eo pipefail
app=Payload/Trail.app
mkdir -p "$app/Frameworks"
sed 's/Prism/Trail/g;s/example.prism/example.trail/g' Examples/Info.plist > "$app/Info.plist"
plutil -insert MinimumOSVersion -string "16.0" "$app/Info.plist"
flags=(-parse-as-library -O -target arm64-apple-ios16.0 -I . -F"$app/Frameworks")
for name in RateKit RailKit; do
  fw="$app/Frameworks/$name.framework"
  mkdir -p "$fw"
  sed "s/Prism/$name/g;s/example.prism/example.$name/g;s/APPL/FMWK/g" Examples/Info.plist > "$fw/Info.plist"
  if [ "$name" = RailKit ]; then flags+=(-framework RateKit); fi
  xcrun --sdk iphoneos swiftc "${flags[@]}" -emit-module -emit-library -module-name "$name" -Xlinker -install_name -Xlinker "@rpath/$name.framework/$name" "Examples/$name.swift" -o "$fw/$name" -emit-module-path "$name.swiftmodule"
  codesign --force --sign - "$fw"
done
xcrun --sdk iphoneos swiftc "${flags[@]}" -module-name Trail -framework RailKit -Xlinker -rpath -Xlinker @executable_path/Frameworks -Xlinker -dead_strip_dylibs Examples/Trail.swift -o "$app/Trail"
codesign --force --sign - "$app"
zip -qr Trail.ipa "$app"

