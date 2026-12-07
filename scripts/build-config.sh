#!/bin/sh
# 把 config/base.config 与机型增量拼成一份完整 .config
#
# 用法:
#   scripts/build-config.sh <机型> [输出文件]       单机型配置（固件 / kmod 基线）
#   scripts/build-config.sh --image-builder [输出]  构建基底配置：产出 ImageBuilder
#   scripts/build-config.sh --retarget <机型> <输入配置> [输出]
#                                                   把一份已 defconfig 的配置改到另一个机型
#
# 原理: kconfig 按出现顺序处理赋值，后出现的覆盖先出现的，
#       所以「base 在前、机型 delta 在后」就等价于一份完整的机型配置。
#       2026-12 改造前后做了符号级等价验证：13 个机型逐符号比较全部一致。
#
# --image-builder 为什么需要一份单独的配置:
#   ImageBuilder（IB）是「不打镜像、只装预编译包」的工具，它自带一份 bin/packages。
#   要让 IB 能给 13 个机型分别出固件，IB 里必须**同时**有 13 套 modem / wcnss 固件包。
#   所以这份配置做三件事:
#     1) 13 个机型的 CONFIG_PACKAGE_qcom-msm8916-* 全开 → 13 套固件都编出来
#     2) 只选一个代表机型的 DEVICE=y → 本次 make 只出这一套镜像（会被丢弃，
#        IB 才是交付物；选一个是为了让 target/install 有活干，顺带自检）
#     3) CONFIG_IB=y → make 额外产出 openwrt-imagebuilder-*.tar.zst
#   代价是代表机型那套丢弃用的镜像会把 13 套固件都装进去（体积虚高），
#   但它不发布，只多花几十秒，换来的是「零风险」——不用碰 DEVICE_PACKAGES 的
#   tristate 语义（=m 在非 kmod 包上不一定被 kconfig 接受）。
set -eu

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/.." && pwd)
BASE="$ROOT/config/base.config"

usage() {
	echo "用法:" >&2
	echo "  $0 <机型> [输出文件]        单机型配置" >&2
	echo "  $0 --image-builder [输出]   构建基底配置（产 ImageBuilder）" >&2
	echo "  $0 --retarget <机型> <输入配置> [输出]" >&2
	echo "                              把已 defconfig 的配置改到另一个机型" >&2
	echo "" >&2
	echo "可用机型:" >&2
	for f in "$ROOT"/config/devices/*.config; do
		[ -e "$f" ] || continue
		printf '  - %s\n' "$(basename "$f" .config)" >&2
	done
	exit 1
}

if [ ! -f "$BASE" ]; then
	echo "错误: 缺少 $BASE" >&2
	exit 1
fi

MODE="${1:-}"
[ -n "$MODE" ] || usage

case "$MODE" in
--image-builder)
	OUT="${2:-}"
	# 代表机型：只影响那份「会被丢弃的镜像」，默认 jz02v10
	REP="${IB_DEVICE:-jz02v10}"
	REP_FILE="$ROOT/config/devices/$REP.config"
	if [ ! -f "$REP_FILE" ]; then
		echo "错误: 代表机型 $REP 没有 $REP_FILE（可用 IB_DEVICE 覆盖）" >&2
		usage
	fi

	emit() {
		# 1) base 共用部分
		cat "$BASE"
		# 2) 代表机型的完整 delta（含 DEVICE=y 与 PROFILE）
		cat "$REP_FILE"
		# 3) 其余机型的固件包：只要 CONFIG_PACKAGE_/CONFIG_DEFAULT_ 那几行，
		#    目的是把它们编进 bin/packages，供 IB 给对应机型打镜像
		for f in "$ROOT"/config/devices/*.config; do
			d=$(basename "$f" .config)
			[ "$d" = "$REP" ] && continue
			grep -E '^CONFIG_(DEFAULT|PACKAGE)_qcom-msm8916-' "$f" || true
		done
		# 4) 让 make 顺带产出 ImageBuilder
		#
		#    CONFIG_IB_STANDALONE=y 是必须的（默认值也是 y，但上游把它的默认值
		#    绑在 BUILDBOT 上，写死更稳）：它让 IB 把**全部**编出来的包
		#    （13 套 modem/wcnss 固件、luci-app-* 等）拷进 IB 自带的 packages/。
		#    不打开的话，IB 里只放 base-files/libc/kernel 三个包，
		#    repositories.conf 指向上游在线源 —— 而 msm89xx 上游根本没发布过，
		#    13 个机型的 make image 会在装包阶段集体失败。
		echo 'CONFIG_IB=y'
		echo 'CONFIG_IB_STANDALONE=y'
	}

	if [ -n "$OUT" ] && [ "$OUT" != "-" ]; then
		emit >"$OUT"
		echo "已生成 $OUT（image-builder 基底，代表机型 $REP）" >&2
	else
		emit
	fi
	exit 0
	;;
--retarget)
	# 把一份「已经过 make defconfig」的完整配置改到另一个机型。
	#
	# 为什么需要它:
	#   改用 ImageBuilder 之后，只有 build job 真正跑过 defconfig，
	#   13 个 image job 手里没有源码树、也就没法 defconfig。
	#   但 Release 要附 config.<机型>.config（Build_kmods 用它复现内核配置），
	#   而 13 个机型的差异实测就是同样 8 行（DEVICE=y / PROFILE / 3×DEFAULT_qcom / 3×PACKAGE_qcom），
	#   所以直接在 defconfig 后的配置上「删掉所有机型专属行 + 补上目标机型那 8 行」，
	#   结果和「用目标机型配置重新 defconfig」逐符号一致。
	DEV="${2:-}"
	IN="${3:-}"
	OUT="${4:--}"
	if [ -z "$DEV" ] || [ -z "$IN" ]; then
		echo "错误: --retarget 需要 <机型> <输入配置>" >&2
		usage
	fi
	DELTA="$ROOT/config/devices/$DEV.config"
	if [ ! -f "$DELTA" ]; then
		echo "错误: 没有机型「$DEV」的增量文件 $DELTA" >&2
		usage
	fi
	if [ ! -f "$IN" ]; then
		echo "错误: 找不到输入配置 $IN" >&2
		exit 1
	fi

	# 机型专属行的统一特征（=y 与 "# ... is not set" 两种形态都要清掉）。
	# CONFIG_IB / CONFIG_IB_STANDALONE 也要清：输入是「为了产 ImageBuilder」的基底配置，
	# 而输出的 config.<机型>.config 是给 Build_kmods 复现内核配置用的，
	# 带着 CONFIG_IB=y 会让 kmods 那轮也去产一遍 ImageBuilder（又慢又容易挂）。
	STRIP='^#? ?CONFIG_(TARGET_msm89xx_msm8916_DEVICE_|TARGET_PROFILE=|DEFAULT_qcom-msm8916-|PACKAGE_qcom-msm8916-|IB=|IB_STANDALONE=)'

	if [ "$OUT" = "-" ]; then
		grep -vE "$STRIP" "$IN"
		cat "$DELTA"
	else
		{ grep -vE "$STRIP" "$IN"; cat "$DELTA"; } >"$OUT"
		echo "已生成 $OUT（由 $IN 改到机型 $DEV）" >&2
	fi
	exit 0
	;;
--help | -h)
	usage
	;;
esac

DEV="$MODE"
DELTA="$ROOT/config/devices/$DEV.config"

if [ ! -f "$DELTA" ]; then
	echo "错误: 没有机型「$DEV」的增量文件 $DELTA" >&2
	usage
fi

if [ $# -ge 2 ] && [ "$2" != "-" ]; then
	cat "$BASE" "$DELTA" >"$2"
	echo "已生成 $2（$DEV）" >&2
else
	cat "$BASE" "$DELTA"
fi
