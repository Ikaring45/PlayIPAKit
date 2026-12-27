#!/bin/bash
set -eo pipefail
for name in Routes Modal Styled Travel; do
  app="Payload/$name.app"
  mkdir -p "$app"
  sed "s/Prism/$name/g;s/example.prism/example.$name/g" Examples/Info.plist > "$app/Info.plist"
  plutil -insert MinimumOSVersion -string "16.0" "$app/Info.plist"
  if [ "$name" = Routes ] || [ "$name" = Modal ]; then
    fw="$app/Frameworks/Ticket.framework"
    mkdir -p "$fw"
    sed 's/Prism/Ticket/g;s/example.prism/example.ticket/g;s/APPL/FMWK/g' Examples/Info.plist > "$fw/Info.plist"
    xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 -O1 -fobjc-arc -dynamiclib Examples/Ticket.m -framework Foundation -install_name @rpath/Ticket.framework/Ticket -o "$fw/Ticket"
    codesign --force --sign - "$fw"
    xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=16.0 -O1 -fobjc-arc -D"$(echo "$name" | tr a-z A-Z)" Examples/Routes.m -framework UIKit -framework Foundation -F"$app/Frameworks" -framework Ticket -Wl,-rpath,@executable_path/Frameworks -o "$app/$name"
  else
    xcrun --sdk iphoneos swiftc -parse-as-library -O -module-name "$name" -target arm64-apple-ios16.0 "Examples/$name.swift" -o "$app/$name"
  fi
  codesign --force --sign - "$app"
  zip -qr "$name.ipa" "$app"
done
