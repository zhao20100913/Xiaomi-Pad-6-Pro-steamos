#!/bin/sh
# scripts/liuqin-backlight.sh —— 开机把 liuqin 的面板背光点起来。
#
# 为什么需要：kit 的 Debian 配方靠 device/board-overlay 里的
# liuqin-backlight-default.service 点亮 ktz8866 背光，我们的 zaviya/bundle 流程
# 没有搬那个服务，于是 DRM 起来后面板是黑的——屏幕从开机 logo 的灰白直接变黑。
#
# 这里做成宽容版：不校验曲线、不因为读不到字段就退出，等 30 秒等模块加载。
set -u

for i in $(seq 1 30); do
	set -- /sys/class/backlight/*/brightness
	[ -e "$1" ] && break
	sleep 1
done

found=0
for bl in /sys/class/backlight/*; do
	[ -d "$bl" ] || continue
	found=1
	max=$(cat "$bl/max_brightness" 2>/dev/null || echo 0)
	case "$max" in ''|*[!0-9]*|0) max=0 ;; esac
	def=$(cat "$bl/default_brightness" 2>/dev/null || echo "")
	case "$def" in ''|*[!0-9]*) def="" ;; esac

	if [ -n "$def" ] && [ "$max" -gt 0 ] && [ "$def" -gt 0 ] && [ "$def" -le "$max" ]; then
		tgt=$def
	elif [ "$max" -gt 0 ]; then
		tgt=$((max * 3 / 4))
	else
		tgt=200
	fi

	if echo "$tgt" > "$bl/brightness" 2>/dev/null; then
		echo "liuqin-backlight: $(basename "$bl") -> $tgt/$max"
	else
		echo "liuqin-backlight: $(basename "$bl") 写入失败（只读？权限？）" >&2
	fi
done

[ "$found" = 1 ] || echo "liuqin-backlight: 没有 /sys/class/backlight 设备（ktz8866 模块没加载？）" >&2
exit 0
