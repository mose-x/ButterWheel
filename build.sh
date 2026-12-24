#!/bin/bash
# ButterWheel 本地打包：编译 + 生成图标 + 稳定身份签名 + app 外壳
# 用法: ./build.sh [arm64|x86_64|universal]   (默认 universal,Intel 与 Apple Silicon 通吃)
# 产物：./butterwheel（命令行）与 ./ButterWheel.app（双击启动）
set -e
cd "$(dirname "$0")"
ARCH="${1:-universal}"
MIN_OS="13.0"

# 1) 编译（在干净临时目录里签名，避免旁边 Info.plist / Resources 触发 codesign 的 bundle 误判）
STAGE="$(mktemp -d)"
slice() { swiftc -O -target "$1-apple-macosx${MIN_OS}" main.swift -o "$STAGE/bw-$1"; }
case "$ARCH" in
    arm64)    slice arm64;  cp "$STAGE/bw-arm64"  "$STAGE/butterwheel" ;;
    x86_64)   slice x86_64; cp "$STAGE/bw-x86_64" "$STAGE/butterwheel" ;;
    universal) slice arm64; slice x86_64
               lipo -create "$STAGE/bw-arm64" "$STAGE/bw-x86_64" -output "$STAGE/butterwheel" ;;
    *) echo "unsupported arch: $ARCH (want arm64|x86_64|universal)" >&2; exit 1 ;;
esac

# 2) app 图标（缺失时由 gen_butter_v2.py 生成，保证干净克隆可重建）
if [ ! -f ButterWheel.icns ]; then
    python3 gen_butter_v2.py
    iconutil -c icns ButterWheel.iconset -o ButterWheel.icns
fi

# 3) 稳定身份 ad-hoc 签名（identifier 绑定，重编译不掉辅助功能授权）
#    临时目录里没有 Info.plist，codesign 按纯 Mach-O 签，不会把整个目录封成 resources
if [ -f codesign-requirement.txt ]; then
    codesign -f -s - -i com.mose.butterwheel -r codesign-requirement.txt "$STAGE/butterwheel"
fi
cp "$STAGE/butterwheel" butterwheel

# 4) app 外壳（双击启动用）
mkdir -p ButterWheel.app/Contents/MacOS ButterWheel.app/Contents/Resources
cp packaging/Info.plist ButterWheel.app/Contents/Info.plist
cp "$STAGE/butterwheel" ButterWheel.app/Contents/MacOS/butterwheel
cp ButterWheel.icns ButterWheel.app/Contents/Resources/AppIcon.icns

# 5) 整包签名：先内层可执行文件，再 seal 整个 bundle（图标等改动后必须重签）
if [ -f codesign-requirement.txt ]; then
    codesign -f -s - -i com.mose.butterwheel -r codesign-requirement.txt ButterWheel.app/Contents/MacOS/butterwheel
    codesign -f -s - -i com.mose.butterwheel -r codesign-requirement.txt ButterWheel.app
fi

rm "$STAGE/bw-arm64" "$STAGE/bw-x86_64" "$STAGE/butterwheel" 2>/dev/null || true
rmdir "$STAGE" 2>/dev/null || true

echo "构建完成（$ARCH）：./butterwheel 与 ./ButterWheel.app"
lipo -info butterwheel
echo "安装：sudo cp butterwheel /usr/local/bin/ && butterwheel &"
