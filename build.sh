#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app="Linza.app"
bundle=".build/$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources" .build/AppIcon.iconset
cp Resources/Info.plist "$bundle/Info.plist"
swift Tools/Icon.swift "$bundle/Resources" .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$bundle/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swiftc -O -whole-module-optimization -target $arch-apple-macosx14.0 \
        -module-name Linza Sources/*.swift -o ".build/Linza-$arch"
done
lipo -create .build/Linza-arm64 .build/Linza-x86_64 -output "$bundle/MacOS/Linza"
codesign --force --sign - ".build/$app"
codesign --verify --strict ".build/$app"
ditto ".build/$app" "$app"
codesign --verify --strict "$app"
print "Built $PWD/$app"
