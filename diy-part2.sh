#!/bin/bash
#

# Modify default IP
sed -i 's/192.168.1.1/192.168.10.1/g' package/base-files/files/bin/config_generate

# eth0
sed -i "s/ucidef_set_interface_lan 'eth0'/ucidef_set_interface_lan 'br-lan'/" package/base-files/files/etc/board.d/99-default_network

# Modify default theme
sed -i 's/luci-theme-material/luci-theme-argon/g' feeds/luci/collections/luci/Makefile

# 老分支没有这些 feature 伪包（定义在 package/kernel/linux/modules/*.mk 里，
# 例如 master 的 input.mk 有 define Package/input-support，25.12 没有）。
# 但 feeds 里的包是按 master 写的，例如 openstick 的 rmtfs：
#   DEPENDS:=+input-support +libudev-zero +libqrtr +qrtr-ns
# 镜像组装阶段 apk 就会报 "input-support (no such package)"。
# 这里逐个子分支判断：树里没有 Package/<name> 定义，就把依赖从 Makefile 里去掉。
for feat in audio-support video-support input-support dvb-support scanner-support accel-support; do
	if grep -rqs "Package/$feat" package/ 2>/dev/null; then
		continue
	fi
	hits=$(grep -rl --include=Makefile "+$feat" feeds package 2>/dev/null || true)
	[ -n "$hits" ] || continue
	for mk in $hits; do
		sed -i "s/ *+$feat//g" "$mk"
		echo "feeds: $mk 去掉本分支不存在的依赖 +$feat"
	done
done

# DbusSmsForwardCPlus（短信转发）
git clone --depth 1 https://github.com/lkiuyu/DbusSmsForwardCPlus package/DbusSmsForwardCPlus

# 固件覆盖层（files/）+ 软件源生成
#
# 逻辑抽到 scripts/prepare-files.sh：改用 ImageBuilder 出镜像之后，
# 打镜像的 job 手里没有源码树、只有 IB 目录，而 IB 注入覆盖层的唯一方式
# 是 `make image FILES=<目录>`。两处必须产出一模一样的 files/，所以不能各写一份。
chmod +x "$GITHUB_WORKSPACE/scripts/prepare-files.sh"
"$GITHUB_WORKSPACE/scripts/prepare-files.sh" "$GITHUB_WORKSPACE/openwrt/files"
ls -R files


# 压制 GCC 14 类型错误
pwd
ls package/libs/libnftnl/Makefile
sed -i '/^TARGET_CFLAGS += \$(FPIC)/a TARGET_CFLAGS += -Wno-error=incompatible-pointer-types' package/libs/libnftnl/Makefile

# 验证
grep -n "Wno-error=incompatible-pointer-types" package/libs/libnftnl/Makefile && echo "✓ 修复已应用" || echo "✗ 修复失败"

[ -f include/toplevel.mk ] || cd "$GITHUB_WORKSPACE/openwrt" || exit 1
patch -p1 --fuzz=2 <<'EOF'
--- a/include/image.mk
+++ b/include/image.mk
@@ -192,7 +192,6 @@
   -Wno-unit_address_vs_reg \
   -Wno-avoid_unnecessary_addr_size \
   -Wno-alias_paths \
-  -Wno-graph_child_address \
   -Wno-simple_bus_reg
 
 DTC_FLAGS += $(DTC_WARN_FLAGS)
EOF
grep -q 'graph_child_address' include/image.mk && echo "FAIL: image.mk 未修复" || echo "OK: image.mk DTC 参数已修复"


# firewall4 fullcone NAT
#
# 上游 immortalwrt（openwrt-25.12 与 master）本来就自带
#   package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch
# 所以本仓库不再提供自己的副本。以前的 scripts/msm89xx 里存了一份旧版
# （关键行是 zone.dflags.helper = false，上游新版是 true），DIY_P1 会把它
# 覆盖到源码树上，反而把上游较新的实现改回旧内容，之后还得 git checkout 还原。
# 那份副本已删除，这里只负责确认树里确实有 fullcone 补丁。
#
# 2026-12 修正：原先这里用 grep "zone.dflags.helper = false;" 做校验，
# 拿旧版补丁的字符串去匹配上游新版，必然不匹配，于是每次构建都打一条
# "firewall4 patch verify: failed" 的假告警，看起来像 fullcone 丢了，其实没问题。
FW4_PATCH=package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch

if [ -f "$FW4_PATCH" ] && grep -qi 'fullcone' "$FW4_PATCH"; then
	echo "firewall4: 使用上游自带的 fullcone 补丁（$(grep -c '^+' "$FW4_PATCH" 2>/dev/null || echo '?') 行新增）"
else
	FW4_VER=$(sed -n 's/^PKG_SOURCE_VERSION:=//p' package/network/config/firewall4/Makefile 2>/dev/null)
	echo "::warning::firewall4: 树里没有 fullcone 补丁（pin ${FW4_VER:-unknown}），本次固件不含 fullcone NAT，LuCI 里不会出现 fullcone 选项"
	echo "           上游各分支此前都自带该补丁，若突然没有，多半是上游改动或删除，需要重新确认实现方式"
fi


