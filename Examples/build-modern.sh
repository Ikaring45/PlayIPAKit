#!/bin/bash
set -eo pipefail
for name in Greeting Switcher SceneDemo Layout Welcome Panel; do
  app="Payload/$name.app"
  mkdir -p "$app"
  sed "s/Prism/$name/g;s/example.prism/example.$name/g" Examples/Info.plist > "$app/Info.plist"
  plutil -insert MinimumOSVersion -string "16.0" "$app/Info.plist"
  flags=()
  src=Examples/NativeUI.swift
  case "$name" in
    Welcome|Panel) src=Examples/$name.swift;;
    Switcher) flags=(-D INTERACTIVE);;
    SceneDemo)
      src=Examples/Scene.swift
      plutil -insert UIApplicationSceneManifest -json '{"UIApplicationSupportsMultipleScenes":false,"UISceneConfigurations":{"UIWindowSceneSessionRoleApplication":[{"UISceneConfigurationName":"Default","UISceneDelegateClassName":"SceneDemo.SceneDelegate"}]}}' "$app/Info.plist";;
    Layout)
      src=Examples/SwiftApp.swift
      flags=(-D STORY -D OUTLET)
      mkdir -p "$app/Base.lproj"
      plutil -insert UIMainStoryboardFile -string Main "$app/Info.plist"
      xcrun ibtool --compile "$app/Base.lproj/Main.storyboardc" --module Layout --target-device iphone --minimum-deployment-target 16.0 Examples/Layout.storyboard;;
  esac
  xcrun --sdk iphoneos swiftc -parse-as-library -O -module-name "$name" -target arm64-apple-ios16.0 "${flags[@]}" "$src" -o "$app/$name"
  codesign --force --sign - "$app"
  zip -qr "$name.ipa" "$app"
done

