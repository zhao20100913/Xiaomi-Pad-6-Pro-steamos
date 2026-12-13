#!/usr/bin/env bash
# scripts/configure-rootfs.sh —— chroot 进 SteamOS 树做 liuqin 适配（只在 arm64 runner 上跑）。
#
# 做的事（故意很少，一次只改一类东西）：
#   1. /etc/fstab：linux_root / ext4；linux_home /home ext4,nofail
#   2. hostname = liuqin
#   3. 建 steamos 用户（若镜像里没有 UID 1000 用户），密码 steamos
#   4. 停掉依赖 Valve 服务器/VR 硬件的更新服务（steamos-update、atomupd、rauc、bootc、steamos-manager）
#   5. 默认开 SSH 由 ENABLE_SSH=1 控制（首次调试要开，发布固件建议关）
set -euo pipefail
source "$(dirname "$0")/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
TREE="$WORK/tree"
ENABLE_SSH="${ENABLE_SSH:-0}"
KIT_DIR="${KIT_DIR:-$WORK/kit-src}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

require_root
[[ -d "$TREE/usr" ]] || die "没有 $TREE 树（先跑 assemble-rootfs.sh）"

cleanup() {
  for m in dev/pts dev proc sys run; do
    mountpoint -q "$TREE/$m" && umount -l "$TREE/$m" 2>/dev/null || true
  done
}
trap cleanup EXIT

for m in dev dev/pts proc sys run; do
  mkdir -p "$TREE/$m"
  mount --bind "/$m" "$TREE/$m"
done
cp -f /etc/resolv.conf "$TREE/etc/resolv.conf"

cat > "$TREE/etc/fstab" <<'EOF'
# <file system>            <mount point> <type> <options>              <dump> <pass>
PARTLABEL=linux_root       /             ext4   defaults,noatime       0      1
PARTLABEL=linux_home       /home         ext4   defaults,nofail        0      2
tmpfs                      /tmp          tmpfs  defaults,nosuid,nodev  0      0
EOF
log "已写 /etc/fstab"

echo liuqin > "$TREE/etc/hostname"

chroot "$TREE" /bin/bash -euo pipefail <<'CHROOT'
export DEBIAN_FRONTEND=noninteractive
if ! getent passwd 1000 >/dev/null; then
  groupadd -f wheel || true
  useradd -m -u 1000 -s /bin/bash -G wheel,video,render,input,audio -c "SteamOS" steamos || true
  echo 'steamos:steamos' | chpasswd
  echo "已建用户 steamos（密码 steamos，登录后立刻改）"
else
  echo "UID 1000 已存在: $(getent passwd 1000 | cut -d: -f1)"
fi
# 离线停用：删 wants 软链并 mask（不依赖 dbus）
# 前一组是 Valve 更新链（依赖 Valve 服务器/只读根），后一组是 Steam Frame 的
# VR/FPGA/风扇/电源监测/adb 等专用服务——liuqin 上没有这些硬件，留着只会刷失败日志。
for unit in steamos-update.service atomupd.service atomupd-daemon.service rauc.service \
            bootc-fetch-apply-updates.service steamos-manager.service steamos-boot.service \
            deckard-audio-setup.service deckard-boot-images.service deckard-charger.service \
            deckard-fan-control.service deckard-fpga-resume.service deckard-fpga.service \
            deckard-led-control.service deckard-power-monitor.service deckard-typec-logger.service \
            dsp_service.service steamvr-program-ble.service steamvr-set-kernel-thread-priorities.service \
            steamvr-v4l2loopback.service gpu-trace.service iris-driver-rebind.service \
            setubootenv.service adbd.service adbd-pre.service adbd-post.service usb-gadget.service; do
  find /etc/systemd/system -maxdepth 3 -type l -name "$unit" -delete 2>/dev/null || true
  ln -sfn /dev/null "/etc/systemd/system/$unit" 2>/dev/null || true
done
# 用户级也要 mask：steamos-manager.service 是 Type=notify-reload + BusName=com.steampowered.SteamOSManager1，
# 镜像里没有对应的 root daemon，它会一直"启动中"，把用户会话里所有依赖它的 job 全堵住
# —— gamescope 因此永远起不来（journal 里连条目都没有）。真机 2026-12-13 已确认。
for unit in steamos-manager.service; do
  mkdir -p /etc/systemd/user
  ln -sfn /dev/null "/etc/systemd/user/$unit" 2>/dev/null || true
done
CHROOT

# 每次启动后把诊断落盘，黑屏时能事后取证。
cat > "$TREE/etc/systemd/system/liuqin-bootlog.service" <<'UNIT'
[Unit]
Description=Dump boot diagnostics to /var/log
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'dmesg > /var/log/liuqin-dmesg.txt 2>&1; { ls -l /sys/class/backlight; cat /sys/class/backlight/*/brightness; } > /var/log/liuqin-backlight.txt 2>&1; { systemctl --no-pager --failed; systemctl --no-pager list-units --type=service --state=running; } > /var/log/liuqin-units.txt 2>&1'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
UNIT
chroot "$TREE" /bin/bash -c 'systemctl enable liuqin-bootlog.service 2>/dev/null || true' || true
log "已装 liuqin-bootlog.service（启动诊断落盘）"

# USB 网络：黑屏时也能 ssh 进去（RNDIS 10.0.0.2 / ECM 10.1.0.2）。
install -m 0755 "$REPO_ROOT/scripts/liuqin-usbnet.sh" "$TREE/usr/local/bin/liuqin-usbnet"
cat > "$TREE/etc/systemd/system/liuqin-usbnet.service" <<'UNIT'
[Unit]
Description=liuqin USB network gadget (debug channel)
After=systemd-modules-load.service
Before=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/liuqin-usbnet up
ExecStop=/usr/local/bin/liuqin-usbnet down

[Install]
WantedBy=multi-user.target
UNIT
# 让 NetworkManager 别去抢这两个接口，否则会 DHCP 掉静态地址
mkdir -p "$TREE/etc/NetworkManager/conf.d"
cat > "$TREE/etc/NetworkManager/conf.d/99-liuqin-usb.conf" <<'UNIT'
[keyfile]
unmanaged-devices=interface-name:usb0;interface-name:usb1
UNIT
chroot "$TREE" /bin/bash -c 'systemctl enable liuqin-usbnet.service 2>/dev/null || echo "usbnet 服务 enable 失败"' || true
log "已装 liuqin-usbnet.service（USB 网络调试通道）"

# 板级支持包：kit 的 device/board-overlay（55 个文件）。
# 里面有充电（liuqin-charge-thermal）、小米电池认证（mipps）、RTC 存取、
# WLAN/BT MAC 预置、显示策略、存储保护。之前只零散搬了 storage-guard，
# 所以真机上「充电不可用」。
if [[ -d "$KIT_DIR/device/board-overlay" ]]; then
  rsync -aHA --numeric-owner "$KIT_DIR/device/board-overlay/" "$TREE/"
  chroot "$TREE" /bin/bash -c '
    for u in liuqin-charge-thermal.service liuqin-mipps-battery-auth.service \
             liuqin-mipps-auth.path liuqin-display-policy.service \
             liuqin-rtc-restore.service liuqin-rtc-save.timer \
             liuqin-wlan-mac.service liuqin-bt-preconfigure.service; do
      systemctl enable "$u" >/dev/null 2>&1 || true
    done
  ' || true
  log "已铺 kit board-overlay（充电/电池认证/RTC/MAC/显示策略）"
else
  warn "没有 $KIT_DIR/device/board-overlay，跳过板级支持包"
fi

# 桌面会话：本机 gamescope-wayland 起不来（journal 里连条目都没有），没有合成器
# 接管 → 首帧后 38 秒 DPMS 关面板，表现为「开机动画后黑屏」。
# sddm 会话优先级：/var/lib/sddm/state.conf 的 [Last] 高于 sddm.conf.d 的 [Autologin]，
# 两处都得改，只加 drop-in 无效。
SDDM_CONF="$TREE/etc/sddm.conf.d/steamos.conf"
if [[ -f "$SDDM_CONF" ]]; then
  sed -i -e 's#^Session=gamescope-wayland\.desktop#Session=plasma.desktop#' \
         -e 's#^Session=/usr/share/wayland-sessions/gamescope-wayland\.desktop#Session=/usr/share/wayland-sessions/plasma.desktop#' \
         "$SDDM_CONF"
  log "sddm steamos.conf → Plasma"
fi
mkdir -p "$TREE/var/lib/sddm" "$TREE/etc/sddm.conf.d"
STATE="$TREE/var/lib/sddm/state.conf"
if [[ -f "$STATE" ]]; then
  sed -i -e 's#^Session=/usr/share/wayland-sessions/gamescope-wayland\.desktop#Session=/usr/share/wayland-sessions/plasma.desktop#' \
         -e 's#^Session=gamescope-wayland\.desktop#Session=plasma.desktop#' "$STATE"
else
  printf '[Last]\nSession=/usr/share/wayland-sessions/plasma.desktop\nUser=steamos\n' > "$STATE"
fi
printf '[Autologin]\nUser=steamos\nSession=plasma.desktop\n' > "$TREE/etc/sddm.conf.d/zz-liuqin-plasma.conf"
if [[ -f "$TREE/usr/share/wayland-sessions/plasma.desktop" ]]; then
  log "默认会话 = Plasma"
else
  warn "镜像里没有 plasma.desktop，桌面可能仍起不来"
fi

# 屏幕：kit 的 Debian 配方靠 board-overlay 的 liuqin-backlight-default 点背光，
# 我们这条流程没有那个服务 —— 不补的话 DRM 起来后面板全黑（开机 logo 灰 → 黑屏）。
install -m 0755 "$REPO_ROOT/scripts/liuqin-backlight.sh" "$TREE/usr/local/bin/liuqin-backlight"
install -d "$TREE/etc/systemd/system"
cat > "$TREE/etc/systemd/system/liuqin-backlight.service" <<'UNIT'
[Unit]
Description=Turn on the liuqin panel backlight
After=systemd-udev-trigger.service
Wants=systemd-udev-trigger.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/liuqin-backlight
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target graphical.target
UNIT
chroot "$TREE" /bin/bash -c 'systemctl enable liuqin-backlight.service 2>/dev/null || echo "backlight 服务 enable 失败"' || true
log "已装 liuqin-backlight.service（面板背光）"

if [[ "$ENABLE_SSH" == 1 ]]; then
  chroot "$TREE" /bin/bash -c 'systemctl enable ssh 2>/dev/null || systemctl enable sshd 2>/dev/null || echo "没有 ssh 服务，跳过"' || true
  log "SSH 已尝试启用"
else
  chroot "$TREE" /bin/bash -c 'systemctl disable ssh 2>/dev/null; systemctl disable sshd 2>/dev/null; true' || true
fi

# 首启先停在 multi-user：真机第一次进桌面若黑屏，TTY 与 SSH 还在，能继续查。
# 验证过 TTY/网络后再把 default.target 切回 graphical.target（`systemctl set-default graphical`）。
if [[ "${DEBUG_BOOT:-1}" == 1 ]]; then
  ln -sfn /usr/lib/systemd/system/multi-user.target "$TREE/etc/systemd/system/default.target"
  log "default.target → multi-user（调试期；验证后 systemctl set-default graphical.target）"
fi

log "configure 完成"
