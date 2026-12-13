#!/bin/sh
# scripts/liuqin-touch-mode.sh —— 按当前配置的桌面会话选择触控校准矩阵。
#
# Game Mode（gamescope）用旋转 shader 转画面，KMS 不转平面，而触控上报的是面板原生
# 竖屏坐标，gamescope 又转一次 → 实际多转了顺时针 90°。要用逆时针 90° 抵消：
#     (x,y) → (y, 1-x)   ⇒   "0 1 0 -1 0 1"
# Plasma 走 KMS 旋转，内核自己会把触控一起转，**不需要**这个矩阵。
#
# 所以不能在镜像里写死一条全局规则（会让 Plasma 下多转 90°），改为开机时按
# sddm 当前配置的会话写/删这条规则。必须在 sddm 之前完成，不能等到会话启动时
# 再触发 input 子系统的 udev —— 真机验证过，那样会打断面板/触摸初始化，直接黑屏。
set -u

RULE=/etc/udev/rules.d/99-liuqin-touch.rules
MATRIX="0 1 0 -1 0 1"
log() { echo "[liuqin-touch-mode] $*"; }

# sddm 的会话优先级：[Last] Session（state.conf）> sddm.conf.d 里的 [Autologin] Session
session=""
if [ -f /var/lib/sddm/state.conf ]; then
	session=$(sed -n 's/^Session=//p' /var/lib/sddm/state.conf | tail -1)
fi
if [ -z "$session" ]; then
	for f in /etc/sddm.conf.d/zz-liuqin-session.conf /etc/sddm.conf.d/steamos.conf; do
		[ -f "$f" ] || continue
		s=$(sed -n 's/^Session=//p' "$f" | tail -1)
		[ -n "$s" ] && { session=$s; break; }
	done
fi
log "配置的会话: ${session:-<unknown>}"

case "$session" in
*gamescope*)
	mkdir -p "$(dirname "$RULE")"
	printf '%s\n' \
	  'SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="NVTCapacitiveTouchScreen", ENV{LIBINPUT_CALIBRATION_MATRIX}="'"$MATRIX"'"' \
	  > "$RULE"
	log "Game Mode → 写触控矩阵 $MATRIX"
	;;
*)
	if [ -f "$RULE" ]; then
		rm -f "$RULE"
		log "Plasma/其它 → 删除触控矩阵（KMS 旋转已经对）"
	else
		log "Plasma/其它 → 无需触控矩阵"
	fi
	;;
esac

if command -v udevadm >/dev/null 2>&1; then
	udevadm control --reload-rules 2>/dev/null || true
	udevadm trigger --subsystem-match=input --action=change 2>/dev/null || true
fi
exit 0
