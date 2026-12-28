#!/bin/bash
set -euo pipefail
version="${XCODE_VERSION:-26.6}"
case "$version" in
  26.6|27.2) ;;
  *) echo "Unsupported Xcode version: $version" >&2; exit 1 ;;
esac
path="/Applications/Xcode_${version}.app/Contents/Developer"
if [[ ! -d "$path" ]]; then
  echo "Xcode ${version} is missing. Check runner-images before changing Scripts/select_xcode.sh." >&2
  ls -d /Applications/Xcode*.app || true
  exit 1
fi
export DEVELOPER_DIR="$path"
if [[ -n "${GITHUB_ENV:-}" ]]; then printf 'DEVELOPER_DIR=%s\n' "$path" >> "$GITHUB_ENV"; fi
sw_vers; uname -m; xcodebuild -version; xcrun swift --version; xcodebuild -showsdks
xcodebuild -version | grep -Fx "Xcode $version"
xcrun --sdk iphoneos --show-sdk-version
xcrun --sdk iphonesimulator --show-sdk-version
