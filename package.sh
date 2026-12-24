#!/bin/bash
# ButterWheel git/发布打包：从「干净源集合」重建并产出可分发 artifacts。
#
# 与 build.sh(本地打包)的区别:
#   build.sh   直接在工作目录构建,供本地开发/安装。
#   package.sh 只取「会被 git 收录的文件」(tracked + 未忽略的 untracked),
#              拷进全新临时目录重建 —— 等价于 fresh clone / CI,
#              用来证明提交源集合自洽、不依赖任何本地构建产物。
#
# 用法: ./package.sh [version] [arm64|x86_64|universal]
#       默认 version=1.0.0, arch=universal(Intel 与 Apple Silicon 通吃)
# 产物: dist/ButterWheel-<ver>-macos-<arch>.dmg / .zip
set -e
cd "$(dirname "$0")"
VERSION="${1:-1.0.0}"
ARCH="${2:-universal}"
case "$ARCH" in arm64|x86_64|universal) ;; *) echo "unsupported arch: $ARCH" >&2; exit 1 ;; esac
NAME="ButterWheel-${VERSION}-macos-${ARCH}"

STAGE="$(mktemp -d)"
SRC="$STAGE/src"
mkdir -p "$SRC"

# 1) 导出干净源集合(尊重 .gitignore),模拟 fresh clone
git ls-files --cached --others --exclude-standard -z | while IFS= read -r -d '' f; do
    mkdir -p "$SRC/$(dirname "$f")"
    cp "$f" "$SRC/$f"
done
echo "== 干净源集合 =="
(cd "$SRC" && find . -type f | sort)

# 2) 在干净目录里走本地打包同一套逻辑(编译/生成图标/签名/app 外壳)
bash "$SRC/build.sh" "$ARCH"

# 3) 签名自检(严格)
codesign --verify --strict "$SRC/butterwheel"
codesign --verify --strict "$SRC/ButterWheel.app"
echo "== 签名校验通过 =="
lipo -info "$SRC/ButterWheel.app/Contents/MacOS/butterwheel"

# 4) 产出 artifacts
mkdir -p dist
# 4a) DMG(含 Applications 快捷方式,可拖拽安装;用原生 hdiutil,不依赖 create-dmg)
DMGROOT="$STAGE/dmg"
mkdir -p "$DMGROOT"
cp -R "$SRC/ButterWheel.app" "$DMGROOT/ButterWheel.app"
ln -s /Applications "$DMGROOT/Applications"
hdiutil create -volname "ButterWheel" -srcfolder "$DMGROOT" -ov -format UDZO "dist/${NAME}.dmg" >/dev/null
# 4b) zip(ditto 保留签名/资源,适合 GitHub Release)
ditto -c -k --sequesterRsrc --keepParent "$SRC/ButterWheel.app" "dist/${NAME}.zip"

# 5) 清理 staging
rm -r "$STAGE"

echo
echo "== 发布产物 =="
ls -la dist/
echo "== SHA256 =="
shasum -a 256 "dist/${NAME}.dmg" "dist/${NAME}.zip"
