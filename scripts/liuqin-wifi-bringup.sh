#!/bin/sh
# scripts/liuqin-wifi-bringup.sh —— 主动加载 ath11k 并把现场写进日志。
#
# 背景（真机 2026-12-13）：WCN6855 的蓝牙侧已经在跑（hci0: setting up wcn6855），
# PCIe 主机桥也注册了，但 ath11k 是模块、始终没有出现 wlan0。
# 最可能是模块依赖表没生成（我们的流水线从来没有跑 depmod），udev 无法自动加载。
# 这个脚本开机兜底一次：depmod → modprobe → 记录 PCI 设备、模块、dmesg。
set -u
LOG=/var/log/liuqin-wifi.log
log() { echo "[liuqin-wifi] $*"; }

{
	echo "=== liuqin wifi bringup $(date -u 2>/dev/null) ==="
	echo "--- uname ---"; uname -r
	echo "--- modules dir ---"; ls -1 /usr/lib/modules 2>&1
	echo "--- ath11k files ---"
	find /usr/lib/modules -name 'ath11k*.ko*' 2>/dev/null | head -10
	echo "--- modules.dep ---"
	ls -l /usr/lib/modules/*/modules.dep 2>&1 | head -3
	echo "--- qualcomm pci devices (vendor 0x17cb) ---"
	for d in /sys/bus/pci/devices/*; do
		[ -e "$d/vendor" ] || continue
		v=$(cat "$d/vendor" 2>/dev/null)
		case "$v" in *17cb*) echo "$(basename "$d") vendor=$v device=$(cat "$d/device" 2>/dev/null)";; esac
	done
	echo "--- depmod ---"
	if command -v depmod >/dev/null 2>&1; then
		depmod -a 2>&1 | tail -5
		echo "depmod rc=$?"
	else
		echo "没有 depmod"
	fi
	echo "--- modprobe ---"
	if command -v modprobe >/dev/null 2>&1; then
		modprobe ath11k 2>&1 || echo "modprobe ath11k 失败 rc=$?"
		modprobe ath11k_pci 2>&1 || echo "modprobe ath11k_pci 失败 rc=$?"
	else
		echo "没有 modprobe"
	fi
	sleep 10
	echo "--- lsmod ---"
	lsmod 2>/dev/null | grep -Ei 'ath11k|mhi|qrtr|cnss|qcom' || echo "(无相关模块)"
	echo "--- ip link ---"
	ip -o link 2>/dev/null | cut -d: -f2 | tr -d ' ' || true
	echo "--- dmesg ---"
	dmesg 2>/dev/null | grep -iE 'ath11k|pcie|wcn|cnss|firmware|mhi' | tail -80
} > "$LOG" 2>&1

log "已写 $LOG"
exit 0
