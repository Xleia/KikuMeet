#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BUNDLE_ID="${BUNDLE_ID:-com.asakai.practice}"
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || { echo 'Invalid bundle identifier'; exit 1; }
mkdir -p out
xcodebuild -project Asakai.xcodeproj -scheme Asakai -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath DerivedData/device \
  ASAKAI_BUNDLE_ID="$BUNDLE_ID" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build 2>&1 | tee out/device-build.log
APP='DerivedData/device/Build/Products/Release-iphoneos/Asakai.app'
[[ -d "$APP" && -f "$APP/Info.plist" && -x "$APP/Asakai" ]]
# Linkers can add an ad-hoc signature even if Xcode signing is disabled. Strip it if present.
# Never sign or use a provisioning profile in this pipeline.
if codesign -d "$APP/Asakai" >/dev/null 2>&1; then codesign --remove-signature "$APP/Asakai"; fi
[[ ! -e "$APP/_CodeSignature" && ! -e "$APP/embedded.mobileprovision" ]]
{
  plutil -lint "$APP/Info.plist"
  file "$APP/Asakai"
  [[ "$(lipo -archs "$APP/Asakai")" == 'arm64' ]]
  xcrun vtool -show-build "$APP/Asakai"
  if codesign -d "$APP/Asakai" >/dev/null 2>&1; then echo 'Unexpected signature'; exit 1; fi
} 2>&1 | tee out/device-validation.txt
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
mkdir "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/Asakai.app"
rm -f out/Asakai.ipa
# zip explicit directory entries to preserve standard IPA layout.
OUTPUT="$PWD/out/Asakai.ipa"
(cd "$STAGE" && /usr/bin/zip -q -r -y "$OUTPUT" Payload)
python3 Scripts/validate_ipa.py out/Asakai.ipa "$BUNDLE_ID" | tee -a out/device-validation.txt
(cd out && shasum -a 256 Asakai.ipa > Asakai.ipa.sha256)
