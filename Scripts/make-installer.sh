#!/usr/bin/env bash
# 出安装包（`.pkg`）。**登录自启由这个包的 postinstall 注册**，不由 App 自己写。
#
# 为什么单独一条（2026-12-02 人类主人令）：
# 「网关随系统启动必须是在执行了安装程序之后才有的，不能你直接用开发环境里的打包程序实现。」
# 所以「打 app」和「出安装程序」是两件事：
#   build-app.sh     → dist/<名字>.app（开发用；**不注册任何登录项**）
#   make-installer.sh → dist/DoyahStudio-<版本>.pkg（用户装了这个，才有登录自启）
#
# 用法：./Scripts/make-installer.sh [app 名] [版本]
#   例：./Scripts/make-installer.sh DoyahStudio-beta1.3.app 1.3
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="${1:-DoyahStudio-beta1.3.app}"
VERSION="${2:-1.3}"
SRC="dist/${APP_NAME}"

if [[ ! -d "${SRC}" ]]; then
  echo "错误：找不到 ${SRC}；先跑 Scripts/build-app.sh" >&2
  exit 1
fi

if [[ ! -x "Scripts/installer/postinstall" ]]; then
  chmod +x "Scripts/installer/postinstall"
fi

STAGE="dist/pkg-root"
rm -rf "${STAGE}"
mkdir -p "${STAGE}/Applications"
# 用 ditto 保资源叉与权限（cp -R 会丢扩展属性，签名/图标可能受影响）
ditto "${SRC}" "${STAGE}/Applications/${APP_NAME}"

OUT="dist/DoyahStudio-${VERSION}.pkg"
rm -f "${OUT}"
pkgbuild \
  --root "${STAGE}" \
  --scripts "Scripts/installer" \
  --identifier "studio.doyah.DoyahStudio" \
  --version "${VERSION}" \
  --install-location "/" \
  "${OUT}"

echo "产物：${OUT}（$(du -h "${OUT}" | cut -f1)）"
echo "包内应用：Applications/${APP_NAME}"
echo "登录项脚本：Scripts/installer/postinstall（装到 / 时由 Installer 以 root 执行）"
echo
echo "用户侧安装（需要管理员身份）：sudo installer -pkg ${OUT} -target /"
echo "或双击 pkg 走图形安装（更推荐：用户是自己在装，而不是被 sudo 代装）"
