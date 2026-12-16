#!/bin/sh
# 按触发参数从 ib-pkgs.txt 里剔除固件包（只影响 image 阶段，不重编 ImageBuilder）
#
# 用法:
#   scripts/ib-drop-packages.sh <ib-pkgs.txt> <要剔除的包名列表>
#
#   <要剔除的包名列表> 空格 / 逗号 / 分号分隔，如:
#     "docker dockerd containerd runc docker-compose"
#
# 结果写回 <ib-pkgs.txt>：在清单末尾追加 -<包名>。
# 这是 ImageBuilder 文档化的剔除写法 —— target/imagebuilder/files/Makefile 里
#   BUILD_PACKAGES := $(filter-out $(filter -%,$(BUILD_PACKAGES)) ...,$(BUILD_PACKAGES))
# 对 USER_PACKAGES + DEFAULT_PACKAGES 的合并结果做过滤，所以对我们显式传的清单同样生效。
#
# 三条约束:
#   1. 只能剔「清单里本来就有的包」。清单来自固件 manifest（411 个真实包名），
#      写错名字 IB 会静默忽略 —— 这里提前报错，免得以为剔掉了其实没剔。
#   2. -<包名> 只把它从显式安装列表里去掉；如果别的包硬依赖它，apk 仍会作为依赖装回来。
#      最终是否真没了，以产物里的 *.manifest 为准。
#   3. kernel / base-files / libc 等由 IB 按版本自己补的底层包不允许剔。
set -eu

LIST="${1:-}"
DROP_RAW="${2:-}"

if [ -z "$LIST" ] || [ ! -f "$LIST" ]; then
	echo "用法: $0 <ib-pkgs.txt> <包名...>" >&2
	exit 1
fi

# 逗号、分号也当分隔符（和 Build_kmods 的 packages 输入习惯一致）
DROP=$(printf '%s\n' "$DROP_RAW" | tr ',;' '  ')
if [ -z "$(printf '%s' "$DROP" | tr -d '[:space:]')" ]; then
	echo "剔除列表为空，不改动 $LIST"
	exit 0
fi

ALL=$(tr '\n' ' ' < "$LIST")
ADDED=""
N=0

for p in $DROP; do
	case "$p" in
		kernel | base-files | libc | libgcc1 | libpthread | librt | libatomic1 | libstdcpp6)
			echo "错误: $p 是 IB 按版本自己补的底层包，不能剔除" >&2
			exit 1
			;;
	esac
	case "$p" in
		'' | *[!a-z0-9.+-]*)
			echo "错误: 包名 '$p' 含非法字符（只允许小写字母、数字和 . + -）" >&2
			exit 1
			;;
	esac
	case " $ALL " in
		*" $p "*) ;;
		*)
			echo "错误: 清单里没有包 '$p'（只有固件里本来就有的包才能剔）" >&2
			near=$(printf '%s\n' $ALL | grep -F -- "$p" | head -5 | tr '\n' ' ')
			[ -z "$near" ] || echo "  名字相近的有: $near" >&2
			exit 1
			;;
	esac
	case " $ADDED " in
		*" -$p "*) continue ;;
	esac
	ADDED="$ADDED -$p"
	N=$((N + 1))
done

printf '%s %s\n' "$ALL" "$ADDED" | sed 's/  */ /g; s/^ //; s/ $//' >"$LIST"
echo "已剔除 $N 个包:$ADDED"
