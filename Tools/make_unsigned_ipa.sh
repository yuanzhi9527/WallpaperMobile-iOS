#!/usr/bin/env bash
# 在 macOS 上产出一个未签名 .ipa（可直接喂给 Windows 的 Sideloadly 重签）。
# 云 Mac / 朋友的 Mac 上都能跑：
#
#   bash Tools/make_unsigned_ipa.sh
#
# 产物：build/WallpaperMobile-unsigned.ipa
set -euo pipefail

cd "$(dirname "$0")/.."

SDK="iphoneos"
CONFIG="Release"
APP="build/DerivedData/Build/Products/Release-iphoneos/WallpaperMobile.app"

echo "==> 生成工程"
python3 Tools/generate_project.py

echo "==> 静态检查"
python3 Tools/validate_project.py

echo "==> 构建（关闭签名）"
rm -rf build
mkdir -p build
xcodebuild build \
  -project WallpaperMobile.xcodeproj \
  -scheme WallpaperMobile \
  -configuration "$CONFIG" \
  -sdk "$SDK" \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  ONLY_ACTIVE_ARCH=NO \
  | tee build/build.log

if [ ! -d "$APP" ]; then
  echo "!! 没找到 WallpaperMobile.app，构建可能失败了"
  grep -E "error:" build/build.log | sed 's/^ *//' | sort -u | head -60
  exit 1
fi

echo "==> 打包 IPA"
mkdir -p build/Payload
cp -R "$APP" build/Payload/
( cd build && zip -qry WallpaperMobile-unsigned.ipa Payload )

echo
echo "完成：build/WallpaperMobile-unsigned.ipa"
shasum -a 256 build/WallpaperMobile-unsigned.ipa
echo
echo "下一步：把这个 ipa 拷到 Windows，用 Sideloadly 以你的 Apple ID 签名安装。"
echo "详见 Docs/07-build-without-mac.md"