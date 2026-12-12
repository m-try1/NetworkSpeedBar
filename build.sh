#!/bin/bash
# Build NetworkSpeedBar.app with only the Command Line Tools (no Xcode.app).
# Usage: ./build.sh            -> build/NetworkSpeedBar.app (release, ad-hoc signed)
set -euo pipefail
cd "$(dirname "$0")"

NAME=NetworkSpeedBar
BUNDLE_ID=com.zhangdashu.NetworkSpeedBar
MIN_MACOS=13.0
SRC=NetworkSpeedBar
APP=build/$NAME.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

SDK=$(xcrun --show-sdk-path)
ARCH=$(uname -m)

# Swift sources (Assets.xcassets is not compiled: needs actool from Xcode;
# the app icon comes from AppIcon.icns via CFBundleIconFile).
find "$SRC" -name '*.swift' -print0 | xargs -0 swiftc \
    -O -whole-module-optimization \
    -swift-version 5 \
    -parse-as-library \
    -module-name "$NAME" \
    -sdk "$SDK" \
    -target "$ARCH-apple-macos$MIN_MACOS" \
    -o "$APP/Contents/MacOS/$NAME"

# Info.plist: fill the Xcode build variables.
sed -e "s/\$(EXECUTABLE_NAME)/$NAME/" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/" \
    "$SRC/Resources/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

cp "$SRC/Resources/AppIcon.icns" "$APP/Contents/Resources/"

codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "Built $APP"
