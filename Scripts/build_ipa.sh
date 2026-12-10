#!/bin/bash
# 出未签名 ipa（自签/侧载用）。先 xcodegen generate。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
rm -rf build/unsigned build/Payload build/Wemate-unsigned.ipa
xcodebuild -project Wemate.xcodeproj -scheme Wemate -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build/unsigned CODE_SIGNING_ALLOWED=NO build
APP="build/unsigned/Build/Products/Release-iphoneos/Wemate.app"
test -d "$APP"
mkdir -p build/Payload/Payload
cp -R "$APP" build/Payload/Payload/
(cd build/Payload && /usr/bin/zip -qry ../Wemate-unsigned.ipa Payload)
rm -rf build/Payload
echo "未签名 IPA：$ROOT/build/Wemate-unsigned.ipa"
