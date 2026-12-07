#!/bin/sh
# 算出 ImageBuilder 打镜像时到底该装哪些包
#
# 用法:
#   scripts/ib-packages.sh <IB 目录> <机型> <固件 manifest>
# 输出:
#   一行，直接喂给 `make image PACKAGES="..."`
#
# ── 为什么不能直接拿 CONFIG_PACKAGE_*=y 当包名 ───────────────────────
# 2026-12-07 用 config 里的 437 个 CONFIG_PACKAGE_*=y 当清单，和真实固件
# manifest（411 个包）逐条比对，发现 95 个符号根本不是包：
#
#   1. 编译选项，压根没有 apk：
#        dnsmasq_full_dhcp / dnsmasq_full_dnssec / ATH_DFS / MAC80211_MESH /
#        RTW88_DEBUG / TAR_POSIX_ACL / TAR_ZSTD / input-support /
#        luci-app-passwall_INCLUDE_Xray / luci-app-ssr-plus_INCLUDE_* /
#        knot-resolver_dnstap ...
#      这些是 Config.in 里的 `config PACKAGE_xxx` bool，只是菜单项。
#      塞进 PACKAGES 会让 apk 报 "no such package" 直接失败。
#   2. 库包，真名带 ABI 后缀：
#        libcurl -> libcurl4      libgcc -> libgcc1     libbz2 -> libbz2-1.0
#        libubox -> libubox20260213                    libnettle -> libnettle8
#      符号名是源码包名，装的时候要的是 ABI 包名。
#
# 反过来，manifest 里还有 69 个包是 CONFIG 里没有的（bash、ruby*、unzip、
# 以及上面那些库的 ABI 名）—— 它们是依赖自动拉进来的。
#
# 所以唯一权威的答案就是 manifest 本身：它就是「这台机器的固件实际装了
# 哪些包」。拿它当 PACKAGES，打出来的固件和 buildroot 打的是同一份。
#
# ── 机型差异怎么处理 ────────────────────────────────────────────────
# manifest 来自代表机型（jz02v10）。机型之间的差异只有机型固件包
# （qcom-msm8916-*），所以：
#   1. 基底 = manifest 去掉所有 qcom-msm8916-*
#   2. 加上目标机型的 qcom-msm8916-*（从 IB 的 profile Packages 里取）
#   3. 剔掉「IB 想装但没编」的包（-<包名>，IB 文档化的移除写法）
#
# 第 3 步为什么还需要：IB 的 BUILD_PACKAGES 是
#   USER_PACKAGES + DEFAULT_PACKAGES + profile 的 Target-Profile-Packages + kernel
# 默认清单里有 wpad-basic-wolfssl、block-mount、default-settings-chn、
# kmod-nf-nathelper、kmod-rproc-wcnss、kmod-usb-chipidea、nftables 这 7 个
# 本项目故意没编的（WiFi 用 wpad-mesh-openssl、block-mount 用 mount-utils、
# nftables 用 nftables-json），不剔就是 #7 那次的全员失败。
# ufi001c 的 DEVICE_PACKAGES 里还有个上游笔误 `openstick_tweaks`（下划线，
# 真名 openstick-tweaks），也会被这一步顺手剔掉。
#
# kernel / libc / base-files 不显式给：APK 分支 IB 会自己按版本补
# （BUILD_PACKAGES += base-files=<ver> libc=<ver> kernel=<ver>），
# 重复指定反而可能和它的版本串打架。
set -eu

IB="${1:-}"
DEV="${2:-}"
MAN="${3:-}"

usage() {
	echo "用法: $0 <IB 目录> <机型> <固件 manifest>" >&2
	exit 1
}

[ -n "$IB" ] && [ -d "$IB" ] || usage
[ -n "$DEV" ] || usage
[ -n "$MAN" ] && [ -f "$MAN" ] || usage

# ---- 1) 基底：代表机型实际装进固件的包 ----
# manifest 每行是 "<包名> - <版本>"
BASE=$(sed -n 's/^\([^ ]*\) - .*/\1/p' "$MAN")
NBASE=$(printf '%s\n' "$BASE" | grep -c . || true)
if [ "$NBASE" -lt 200 ]; then
	echo "错误: $MAN 只解析出 $NBASE 个包，manifest 不对（正常 400 上下）" >&2
	head -3 "$MAN" >&2
	exit 1
fi

# 机型固件包只该有目标机型那一套，代表机型的先全部去掉
BASE=$(printf '%s\n' "$BASE" | grep -v '^qcom-msm8916-' || true)
# 这三个由 IB 按版本自己补
BASE=$(printf '%s\n' "$BASE" | grep -vxE 'kernel|libc|base-files' || true)

# ---- 2) 目标机型的机型固件包 + IB 默认清单 ----
INFO=$(cd "$IB" && make -s info 2>/dev/null || true)

DEFPKGS=$(printf '%s\n' "$INFO" | sed -n 's/^Default Packages: *//p' | head -1)
if [ -z "$DEFPKGS" ]; then
	echo "错误: 在 $IB 里跑 make info 拿不到 Default Packages。" >&2
	echo "      说明 IB 目录不完整（缺 include/ 或 .targetinfo）。" >&2
	echo "--- make info 前 20 行 ---" >&2
	printf '%s\n' "$INFO" | head -20 >&2
	exit 1
fi

# profile 段长这样（IB 的 PROFILE_LIST 输出，profile 名是 Device/ 名去掉 DEVICE_）：
#   openstick-mf601:
#       BenTeng OpenStick MF601
#       Packages: openstick-tweaks wpad-basic-wolfssl qcom-msm8916-...
#       hasImageMetadata: 1
PROFPKGS=$(printf '%s\n' "$INFO" | awk -v hdr="openstick-$DEV:" '
	$0 == hdr { found = 1; next }
	found && /^[[:space:]]*Packages: / { sub(/^[[:space:]]*Packages: /, ""); print; exit }
')
if [ -z "$PROFPKGS" ]; then
	echo "错误: 在 make info 里找不到机型 openstick-$DEV 的 Packages。" >&2
	echo "      可选机型如下（看 Available Profiles 段）：" >&2
	printf '%s\n' "$INFO" | sed -n '/^Available Profiles:/,$p' | grep -E '^openstick-[^:]*:$' | sed 's/^/  /' >&2
	exit 1
fi

# 目标机型的机型固件包：profile 里 qcom-msm8916-* 那几项
ADD=$(printf '%s\n' "$PROFPKGS" | tr ' ' '\n' | grep '^qcom-msm8916-' || true)
if [ -z "$ADD" ]; then
	echo "警告: 机型 $DEV 的 profile 里没有 qcom-msm8916-* 固件包" >&2
fi

# ---- 3) 剔掉「IB 想装但没编」的包 ----
# 注意：这里的集合必须用**空格**分隔，不能用换行。
# `case " $ALL " in *" $p "*)` 靠前后空格定界，多行时包名之间是 \n 而不是空格，
# 匹配会全部失败，结果把 DEFAULT_PACKAGES 整份剔光（2026-12-07 踩过）。
BASE_SP=$(printf '%s\n' "$BASE" | grep . | tr '\n' ' ')
ADD_SP=$(printf '%s\n' "$ADD" | grep . | tr '\n' ' ')
ALL=$(printf '%s %s' "$BASE_SP" "$ADD_SP" | tr -s ' ' | sed 's/^ *//; s/ *$//')

MINUS=""
for p in $DEFPKGS $PROFPKGS; do
	case " $ALL " in *" $p "*) continue ;; esac
	case " $MINUS " in *" -$p "*) continue ;; esac
	MINUS="$MINUS -$p"
done

OUT="$ALL"

# ---- 4) 自证：不许把编译选项当包名混进来 ----
# 这类符号的特征：全大写开头，或含 _INCLUDE_ / _full_ 这种子选项命名。
# 逐个包检查（不能对整行 grep，^[A-Z] 只锚行首）。
BAD=$(printf '%s' "$ALL" | tr ' ' '\n' | grep -E '^[A-Z]|_INCLUDE_|_full_' || true)
if [ -n "$BAD" ]; then
	echo "错误: 清单里混进了非包名（编译选项），会导致 apk no such package：" >&2
	printf '%s\n' "$BAD" | sed 's/^/  /' >&2
	exit 1
fi

echo "--- ib-packages（$DEV）---" >&2
echo "  manifest 包数      : $NBASE 个（去掉机型固件包后 $(printf '%s\n' "$BASE" | grep -c .) 个）" >&2
echo "  本机型机型固件包    : $(printf '%s\n' "$ADD" | grep -c . || true) 个 -> $(printf '%s' "$ADD" | tr '\n' ' ')" >&2
echo "  IB DEFAULT_PACKAGES: $(echo $DEFPKGS | wc -w) 个" >&2
echo "  剔除（没编的）      : $(echo $MINUS | wc -w) 个 ->$MINUS" >&2
echo "  最终清单            : $(echo $OUT | wc -w) 个" >&2

# MINUS 第一项自带前导空格，这里统一压一下，避免出现双空格
printf '%s %s\n' "$OUT" "$MINUS" | tr -s ' '
