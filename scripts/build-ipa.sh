#!/usr/bin/env bash
# 在 macOS 上本地跑一遍，产物和 GitHub Actions 完全一致（未签名 ipa）。
# 用法：bash scripts/build-ipa.sh
set -euo pipefail

cd "$(dirname "$0")/.."

echo "==> 生成工程"
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 xcodegen，先执行：brew install xcodegen" >&2
  exit 1
fi
xcodegen generate

echo "==> 清理旧产物"
rm -rf build

echo "==> 编译（不签名）"
xcodebuild \
  -project InkReadPad.xcodeproj \
  -scheme InkReadPad \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -archivePath "$PWD/build/InkReadPad.xcarchive" \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  DEVELOPMENT_TEAM="" \
  archive

echo "==> 打包 ipa"
mkdir -p build/Payload
cp -R build/InkReadPad.xcarchive/Products/Applications/InkReadPad.app build/Payload/
ditto -c -k --sequesterRsrc --keepParent build/Payload build/InkReadPad-unsigned.ipa
ls -lh build/InkReadPad-unsigned.ipa
echo "完成：build/InkReadPad-unsigned.ipa"