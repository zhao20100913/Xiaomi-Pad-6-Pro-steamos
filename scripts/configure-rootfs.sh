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
for unit in steamos-manager.service steamos-manager-session-cleanup.service; do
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
  # 排除存储保护策略声明：rootfs 声明 V2 而我们的 boot.img 没声明（version 0），
  # 契约要求 boot/rootfs 版本一致，否则判「存储保护版本不匹配」。
  # 我们的存储保护是个 stub，不需要这份策略。
  rsync -aHA --numeric-ids --exclude 'etc/liuqin-storage-policy' \
    "$KIT_DIR/device/board-overlay/" "$TREE/"
  rm -f "$TREE/etc/liuqin-storage-policy"
  # kit 仓库里这些脚本是 0700/0600，安装器契约要求 usr/ 下 0755、etc/ 下 0644（root 属主）。
  for d in usr/local/bin usr/local/sbin usr/local/libexec; do
    [[ -d "$TREE/$d" ]] || continue
    find "$TREE/$d" -type f -exec chmod 0755 {} +
  done
  for d in etc/systemd/system etc/udev/rules.d etc/NetworkManager/conf.d usr/share/liuqin; do
    [[ -d "$TREE/$d" ]] || continue
    find "$TREE/$d" -type f -exec chmod 0644 {} +
  done
  # 契约要求这些位于 etc/ 根下的支持信息必须是 root 拥有的 0644 普通文件
  # （overlay 里是 0600，安装器会判「根文件系统支持信息无效」）。
  for f in "$TREE"/etc/liuqin-*; do
    [[ -f "$f" ]] || continue
    chmod 0644 "$f"
    chown 0:0 "$f"
  done
  [[ -d "$TREE/etc/liuqin" ]] && { chmod -R 0644 "$TREE/etc/liuqin"; chown -R 0:0 "$TREE/etc/liuqin"; }
  chown -R 0:0 "$TREE/usr/local" "$TREE/usr/share/liuqin" 2>/dev/null || true
  chown -R 0:0 "$TREE/etc/systemd" "$TREE/etc/udev" "$TREE/etc/NetworkManager" 2>/dev/null || true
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

# 桌面会话：真机 2026-12-13 验证 —— 堵死 gamescope 的是用户级 steamos-manager
# （已在上面的 mask 里解决）和「Steam 客户端没解包」（由 steam-install.service 解决）。
# 两者处理掉之后 Game Mode 能正常进画面，所以默认会话设成 gamescope-wayland，
# Plasma 保留为备用（改 sddm 两处即可切回）。
SDDM_CONF="$TREE/etc/sddm.conf.d/steamos.conf"
if [[ -f "$SDDM_CONF" ]]; then
  sed -i -e 's#^Session=plasma\.desktop#Session=gamescope-wayland.desktop#' \
         -e 's#^Session=/usr/share/wayland-sessions/plasma\.desktop#Session=/usr/share/wayland-sessions/gamescope-wayland.desktop#' \
         "$SDDM_CONF"
  log "sddm steamos.conf → Game Mode (gamescope-wayland)"
fi
mkdir -p "$TREE/var/lib/sddm" "$TREE/etc/sddm.conf.d"
STATE="$TREE/var/lib/sddm/state.conf"
if [[ -f "$STATE" ]]; then
  sed -i -e 's#^Session=/usr/share/wayland-sessions/plasma\.desktop#Session=/usr/share/wayland-sessions/gamescope-wayland.desktop#' \
         -e 's#^Session=plasma\.desktop#Session=gamescope-wayland.desktop#' "$STATE"
else
  printf '[Last]\nSession=/usr/share/wayland-sessions/gamescope-wayland.desktop\nUser=steamos\n' > "$STATE"
fi
printf '[Autologin]\nUser=steamos\nSession=gamescope-wayland.desktop\n' > "$TREE/etc/sddm.conf.d/zz-liuqin-session.conf"
rm -f "$TREE/etc/sddm.conf.d/zz-liuqin-plasma.conf"
if [[ -f "$TREE/usr/share/wayland-sessions/gamescope-wayland.desktop" ]]; then
  log "默认会话 = Game Mode (gamescope-wayland)；Plasma 备用"
else
  warn "镜像里没有 gamescope-wayland.desktop"
fi

# Steam 客户端：镜像只带了 /usr/lib/steam/steam.tar.zst，没解包到用户目录，
# gamescope 能出帧但没有任何 UI 可画（亮着的黑屏）。开机解一次即可。
if [[ -f "$TREE/usr/lib/steam/steam.tar.zst" ]]; then
  cat > "$TREE/etc/systemd/system/steam-install.service" <<'UNIT'
[Unit]
Description=Extract the bundled Steam client into the user's home
After=local-fs.target
Before=sddm.service graphical.target
ConditionPathExists=/usr/lib/steam/steam.tar.zst
ConditionPathExists=!/home/steamos/.local/share/Steam/steamrtarm64

[Service]
Type=oneshot
TimeoutStartSec=1800
RemainAfterExit=yes
ExecStart=/bin/sh -c "mkdir -p /home/steamos/.local/share/Steam; /usr/bin/tar --zstd -xf /usr/lib/steam/steam.tar.zst -C /home/steamos/.local/share/Steam; /usr/bin/chown -R 1000:1000 /home/steamos/.local/share/Steam; /usr/bin/touch /home/steamos/.local/share/Steam/.install-complete; /usr/bin/sync"

[Install]
WantedBy=multi-user.target graphical.target
UNIT
  chroot "$TREE" /bin/bash -c 'systemctl enable steam-install.service >/dev/null 2>&1 || true' || true
  log "已装 steam-install.service（首启解包 Steam 客户端）"
else
  log "镜像里没有 /usr/lib/steam/steam.tar.zst，跳过 Steam 解包"
fi

# 触控：Game Mode 的旋转 shader 会让触控多转 90°，需要逆时针矩阵抵消；
# 但 Plasma 走 KMS 旋转、本来就对，全局矩阵会让它多转 90°。
# 所以不写死规则，改成开机按「当前配置的会话」自动选择（sddm 之前完成）。
install -m 0755 "$REPO_ROOT/scripts/liuqin-touch-mode.sh" "$TREE/usr/local/bin/liuqin-touch-mode"
cat > "$TREE/etc/systemd/system/liuqin-touch-mode.service" <<'UNIT'
[Unit]
Description=Select touch calibration matrix for the configured session
After=multi-user.target systemd-udevd.service
Before=sddm.service graphical.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/liuqin-touch-mode

[Install]
WantedBy=multi-user.target
UNIT
chroot "$TREE" /bin/bash -c 'systemctl enable liuqin-touch-mode.service >/dev/null 2>&1 || true' || true
mkdir -p "$TREE/usr/lib/steamos"
printf '%s\n' \
  'SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="NVTCapacitiveTouchScreen", ENV{LIBINPUT_CALIBRATION_MATRIX}="0 1 0 -1 0 1"' \
  > "$TREE/usr/lib/steamos/liuqin-touch-game.rules"
# Wi-Fi：ath11k 是模块，本流水线从不跑 depmod，udev 可能轮不到它。
# 这里开机兜底：depmod → modprobe → 把 PCI 设备/模块/dmesg 写进 /var/log/liuqin-wifi.log。
install -m 0755 "$REPO_ROOT/scripts/liuqin-wifi-bringup.sh" "$TREE/usr/local/bin/liuqin-wifi-bringup"
cat > "$TREE/etc/systemd/system/liuqin-wifi-bringup.service" <<'UNIT'
[Unit]
Description=Bring up liuqin wifi (ath11k) and record diagnostics
After=systemd-udev-trigger.service
Wants=systemd-udev-trigger.service
Before=NetworkManager.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/liuqin-wifi-bringup

[Install]
WantedBy=multi-user.target
UNIT
chroot "$TREE" /bin/bash -c 'systemctl enable liuqin-wifi-bringup.service >/dev/null 2>&1 || true' || true
log "已装 liuqin-wifi-bringup（depmod + 主动加载 ath11k + 落盘）"

log "已装 liuqin-touch-mode（Game Mode 用矩阵，Plasma 不校准）"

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
