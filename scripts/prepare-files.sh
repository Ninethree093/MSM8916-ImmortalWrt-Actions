#!/bin/sh
# 准备固件里的 /etc 覆盖层（files/），并把软件源按源码版本生成
#
# 用法:
#   scripts/prepare-files.sh <目标目录>
#   不给参数时用 $GITHUB_WORKSPACE/openwrt/files
#
# 为什么单独拆出来:
#   原来这段逻辑写死在 diy-part2.sh 里，只有「在完整源码树里 make」这条路能用。
#   改用 ImageBuilder 出镜像之后，打镜像的 job 手里没有源码树，只有 IB 目录，
#   而 IB 注入覆盖层的唯一方式是 make image FILES=<目录>。
#   两处必须产出一模一样的 files/，所以抽成脚本，谁需要谁调用。
#
# 源码版本来自 $REPO_BRANCH（v25.12.2 / openwrt-25.12 / master）。
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
SRC="$ROOT/scripts/files-8916"

DEST="${1:-}"
if [ -z "$DEST" ]; then
	DEST="${GITHUB_WORKSPACE:-$ROOT}/openwrt/files"
fi

if [ ! -d "$SRC" ]; then
	echo "错误: 缺少覆盖层源目录 $SRC" >&2
	exit 1
fi

# 只能 rm 再 cp -r：目标已存在时 cp -r 会变成 files/files-8916 嵌套，
# 结果时好时坏，排查起来很费劲。
rm -rf "$DEST"
mkdir -p "$(dirname "$DEST")"
cp -r "$SRC" "$DEST"

# 固件里的软件源按源码版本生成（原来写死 pku 镜像的 snapshots，
# 从 tag 编出来也指向快照，不对）：
#   v25.12.2      -> https://downloads.immortalwrt.org/releases/25.12.2
#   openwrt-25.12 -> https://downloads.immortalwrt.org/releases/25.12-SNAPSHOT
#   master        -> https://downloads.immortalwrt.org/snapshots
# 只写 aarch64_generic 的 5 个通用源：本 target（msm89xx/msm8916）上游没有发布，
# releases/*/targets/msm89xx/msm8916/packages 是 404；而 armsr/armv8 的 target 源
# 是给 armsr 设备的，其 kmod 装到 msm8916 上会直接坏，所以一律不写。
case "${REPO_BRANCH:-master}" in
v[0-9]*) VROOT="https://downloads.immortalwrt.org/releases/${REPO_BRANCH#v}" ;;
openwrt-*) VROOT="https://downloads.immortalwrt.org/releases/${REPO_BRANCH#openwrt-}-SNAPSHOT" ;;
*) VROOT="https://downloads.immortalwrt.org/snapshots" ;;
esac
echo "软件源根: $VROOT"

FEED_LIST="base luci packages routing telephony"

mkdir -p "$DEST/etc/apk/repositories.d"
{
	echo "# 自动生成，跟随构建版本 ${REPO_BRANCH:-master}；自定义源写 customfeeds.list"
	for f in $FEED_LIST; do echo "$VROOT/packages/aarch64_generic/$f/packages.adb"; done
} >"$DEST/etc/apk/repositories.d/distfeeds.list"

mkdir -p "$DEST/etc/opkg"
{
	for f in $FEED_LIST; do echo "src/gz immortalwrt_$f $VROOT/packages/aarch64_generic/$f"; done
} >"$DEST/etc/opkg/distfeeds.conf"

echo "--- distfeeds.list ---"
cat "$DEST/etc/apk/repositories.d/distfeeds.list"
echo "--- distfeeds.conf ---"
cat "$DEST/etc/opkg/distfeeds.conf"
