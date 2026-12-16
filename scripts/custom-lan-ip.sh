#!/bin/sh
# 把触发参数 lan_ip 落成首启 uci-defaults 脚本（只影响 image 阶段，不动 IB）
#
# 用法:
#   LAN_IP=192.168.80.1 scripts/custom-lan-ip.sh <覆盖层目录>
#
# 参考 AutoBuildImmortalWrt 把「管理地址」做成触发输入、由 99-custom.sh 在首启落地的做法：
# 编译产物里 base-files 的默认地址是 192.168.10.1（diy-part2.sh 改的）；lan_ip 填别的值时，
# 往覆盖层里放一个 /etc/uci-defaults 脚本，首次启动时 uci set network.lan.ipaddr 即可。
#
# 为什么单独一个脚本、不塞进 prepare-files.sh:
#   prepare-files.sh 在 IB 缓存 key 的 hashFiles 里，改它会让 IB 缓存失效（下次冷编 47 分钟）。
#   管理地址是「打镜像时往覆盖层里多放一个文件」的事，放这里不用动缓存 key。
#   编译路径（diy-part2.sh）也不需要它 —— 那边 base-files 默认地址仍是 192.168.10.1。
# 填默认值时什么都不生成，保证「IB 路径」和「编译路径」的覆盖层一致。
set -eu

DEST="${1:-}"
if [ -z "$DEST" ] || [ ! -d "$DEST" ]; then
	echo "用法: LAN_IP=x.x.x.x $0 <覆盖层目录>" >&2
	exit 1
fi

DEFAULT_LAN_IP="192.168.10.1"
LAN_IP="${LAN_IP:-$DEFAULT_LAN_IP}"

valid_ipv4() {
	printf '%s\n' "$1" | awk -F. '
		NF != 4 { exit 1 }
		{ for (i = 1; i <= 4; i++) {
			if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1
		} }
		{ exit 0 }'
}

if ! valid_ipv4 "$LAN_IP"; then
	echo "错误: lan_ip='$LAN_IP' 不是合法的 IPv4 地址（例: 192.168.10.1）" >&2
	exit 1
fi

if [ "$LAN_IP" != "$DEFAULT_LAN_IP" ]; then
	mkdir -p "$DEST/etc/uci-defaults"
	cat >"$DEST/etc/uci-defaults/99-custom-lan-ip" <<EOF
#!/bin/sh
# 由构建参数 lan_ip=$LAN_IP 生成（默认值 $DEFAULT_LAN_IP 时不生成本文件）
uci set network.lan.ipaddr='$LAN_IP'
uci commit network
exit 0
EOF
	chmod +x "$DEST/etc/uci-defaults/99-custom-lan-ip"
	echo "管理地址覆盖: $LAN_IP（首启 99-custom-lan-ip 生效）"
else
	rm -f "$DEST/etc/uci-defaults/99-custom-lan-ip"
	echo "管理地址: $LAN_IP（默认值，无需首启脚本）"
fi
