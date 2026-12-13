#!/bin/sh
# scripts/liuqin-usbnet.sh —— 给平板开一个 USB 网络接口，黑屏时也能 SSH 进去。
#
# 用 configfs 建两个功能：RNDIS（Windows 认）和 ECM（Linux/macOS 认），
# 各自静态 IP，PC 端手工设成同网段的 .1 就能连。
#   RNDIS → usb0 → 平板 10.0.0.2/24
#   ECM   → usb1 → 平板 10.1.0.2/24
# 内核里 CONFIG_USB_CONFIGFS / RNDIS / ECM / DWC3 都是 =y，不需要额外模块。
set -u
G=/sys/kernel/config/usb_gadget/liuqin
log() { echo "[liuqin-usbnet] $*"; }

wait_link() {
	i=0
	while [ "$i" -lt 40 ]; do
		[ -e "/sys/class/net/$1" ] && return 0
		i=$((i + 1))
		sleep 0.5
	done
	return 1
}

up() {
	[ -d /sys/kernel/config ] || { log "没有 configfs"; return 1; }

	command -v modprobe >/dev/null && modprobe libcomposite 2>/dev/null

	mkdir -p "$G" 2>/dev/null || true
	printf '0x1d6b' > "$G/idVendor" 2>/dev/null || true
	printf '0x0104' > "$G/idProduct" 2>/dev/null || true
	printf '0x0200' > "$G/bcdUSB" 2>/dev/null || true
	printf '0x0100' > "$G/bcdDevice" 2>/dev/null || true

	mkdir -p "$G/strings/0x409" 2>/dev/null || true
	printf 'Xiaomi'          > "$G/strings/0x409/manufacturer" 2>/dev/null || true
	printf 'liuqin debug'    > "$G/strings/0x409/product"      2>/dev/null || true
	printf 'liuqin-0001'     > "$G/strings/0x409/serialnumber" 2>/dev/null || true

	mkdir -p "$G/configs/c.1/strings/0x409" 2>/dev/null || true
	printf 'debug' > "$G/configs/c.1/strings/0x409/configuration" 2>/dev/null || true
	printf '250'   > "$G/configs/c.1/MaxPower" 2>/dev/null || true

	mkdir -p "$G/functions/rndis.usb0" 2>/dev/null || true
	mkdir -p "$G/functions/ecm.usb1" 2>/dev/null || true
	[ -d "$G/functions/rndis.usb0" ] && ln -sf "$G/functions/rndis.usb0" "$G/configs/c.1/" 2>/dev/null || true
	[ -d "$G/functions/ecm.usb1" ] && ln -sf "$G/functions/ecm.usb1" "$G/configs/c.1/" 2>/dev/null || true

	# UDC 可能要等一会儿才出现（USB 角色切换由 PMIC 决定）
	udc=""
	i=0
	while [ "$i" -lt 40 ]; do
		udc=$(ls /sys/class/udc 2>/dev/null | head -1)
		[ -n "$udc" ] && break
		i=$((i + 1))
		sleep 0.5
	done
	if [ -z "$udc" ]; then
		log "没有 UDC（USB 当前不在 peripheral 角色？）"
		return 1
	fi
	log "绑定 UDC: $udc"
	printf '%s' "$udc" > "$G/UDC" 2>/dev/null || { log "UDC 绑定失败"; return 1; }

	if wait_link usb0; then
		ip addr add 10.0.0.2/24 dev usb0 2>/dev/null || true
		ip link set usb0 up 2>/dev/null || true
		log "RNDIS usb0 = 10.0.0.2/24"
	fi
	if wait_link usb1; then
		ip addr add 10.1.0.2/24 dev usb1 2>/dev/null || true
		ip link set usb1 up 2>/dev/null || true
		log "ECM usb1 = 10.1.0.2/24"
	fi
	return 0
}

down() {
	[ -e "$G/UDC" ] && printf '' > "$G/UDC" 2>/dev/null || true
	rm -f "$G/configs/c.1/rndis.usb0" "$G/configs/c.1/ecm.usb1" 2>/dev/null || true
	rmdir "$G/functions/rndis.usb0" "$G/functions/ecm.usb1" 2>/dev/null || true
	rmdir "$G/configs/c.1/strings/0x409" "$G/configs/c.1" 2>/dev/null || true
	rmdir "$G/strings/0x409" "$G" 2>/dev/null || true
	log "已卸载"
}

case "${1:-up}" in
	up) up ;;
	down) down ;;
	*) echo "用法: $0 up|down" >&2; exit 2 ;;
esac
