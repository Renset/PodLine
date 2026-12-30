#!/bin/zsh
# Builds and signs PodLine.app. The signature comes from the keychain: Developer ID, if there is one.
#   OUT=<folder>          build somewhere else, so a running copy is not touched
#   LAB=1                 add the measuring modes (see run.sh)
#   ARCHS="arm64 x86_64"  build for several processors
#   RELEASE=1             add a secure timestamp, which notarization needs
set -e
cd "${0:A:h}"
out=${OUT:-build} app=${OUT:-build}/PodLine.app; helper=com.notfullin.podline.helper
rm -rf $app; mkdir -p $app/Contents/{MacOS,Resources,Library/LaunchServices}; tmp=$(mktemp -d); trap 'rm -rf $tmp' EXIT
sources=(Shared/*.swift Sources/*.swift); flags=(-O -swift-version 5)
[[ -n $LAB ]] && { sources+=(Lab/*.swift); flags+=(-D LAB) }
for arch in ${=ARCHS:-arm64}; do
  t=$arch-apple-macos14.4
  swiftc $flags -target $t -o $tmp/app-$arch $sources &
  main=$!
  clang -O2 -Wall -Wextra -target $t -c Helper/wifi_guard.c -o $tmp/guard-$arch.o
  swiftc -O -swift-version 5 -target $t -import-objc-header Helper/wifi_guard.h -o $tmp/helper-$arch Shared/*.swift Helper/main.swift $tmp/guard-$arch.o \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Helper/Info.plist -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __launchd_plist -Xlinker Helper/launchd.plist
  wait $main
done
lipo -create $tmp/app-* -output $app/Contents/MacOS/podline
lipo -create $tmp/helper-* -output $app/Contents/Library/LaunchServices/$helper
cp Info.plist $app/Contents/
# macOS finds an app by its identifier when it gives access to the local network, so a test build must not share it with the installed app.
[[ -n $LAB ]] && sed -i '' -e 's#<key>CFBundleIdentifier</key><string>com.notfullin.podline<#<key>CFBundleIdentifier</key><string>com.notfullin.podline.lab<#' -e 's#<key>CFBundleName</key><string>PodLine<#<key>CFBundleName</key><string>PodLine Lab<#' $app/Contents/Info.plist
cp -R Resources/ $app/Contents/Resources/
id=$(security find-identity -v -p codesigning | awk '/Developer ID Application/{print $2; exit}')
stamp=--timestamp=none; [[ -n $RELEASE ]] && stamp=--timestamp
codesign --force --options runtime $stamp --identifier $helper --sign "${id:--}" $app/Contents/Library/LaunchServices/$helper
codesign --force --options runtime $stamp --entitlements PodLine.entitlements --sign "${id:--}" $app
codesign --verify --strict --deep $app && echo "built $app"
