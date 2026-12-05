#!/usr/bin/env bash
# arch/configure.sh —— Arch rootfs 的 liuqin 适配：fstab、hostname、用户、服务。
# 比 configure-rootfs.sh（SteamOS 树）简单：这里是正常的 Arch，没有 Frame 的 VR 服务要 mask。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
ROOT="${ROOT:-$WORK/tree}"
ENABLE_SSH="${ENABLE_SSH:-1}"
DEBUG_BOOT="${DEBUG_BOOT:-1}"

require_root
[[ -d "$ROOT/usr" ]] || die "没有 $ROOT（先跑 arch/bootstrap.sh）"

cleanup() {
  for m in dev/pts dev proc sys run; do
    mountpoint -q "$ROOT/$m" && umount -l "$ROOT/$m" 2>/dev/null || true
  done
}
trap cleanup EXIT

for m in dev dev/pts proc sys run; do
  mkdir -p "$ROOT/$m"
  mount --bind "/$m" "$ROOT/$m"
done
cp -f /etc/resolv.conf "$ROOT/etc/resolv.conf"

cat > "$ROOT/etc/fstab" <<'EOF'
# <file system>            <mount point> <type> <options>              <dump> <pass>
PARTLABEL=linux_root       /             ext4   defaults,noatime       0      1
tmpfs                      /tmp          tmpfs  defaults,nosuid,nodev  0      0
EOF
echo liuqin > "$ROOT/etc/hostname"
ln -sfn /usr/share/zoneinfo/Asia/Shanghai "$ROOT/etc/localtime"

# 哈希里有 $6$...，直接塞进未加引号的 heredoc 会被展开；先落到 rootfs 里的临时文件。
openssl passwd -6 -salt liuqin steamos > "$ROOT/root/.pw.hash"
chmod 600 "$ROOT/root/.pw.hash"
chroot "$ROOT" /bin/bash -euo pipefail <<'CHROOT'
set -e
# 用户：steamos / steamos，wheel + sudo
# ALARM 的 rootfs 自带 UID 1000 的 alarm 用户，先清掉再用 1000
if id alarm >/dev/null 2>&1; then userdel -r alarm >/dev/null 2>&1 || userdel alarm >/dev/null 2>&1 || true; fi
for g in wheel video render input audio; do groupadd -f "$g" 2>/dev/null || true; done
if ! id steamos >/dev/null 2>&1; then
  useradd -m -u 1000 -G wheel,video,render,input,audio -s /bin/bash -c "SteamOS" steamos
fi
# 直接写 shadow 哈希：chroot 里 pam_chauthtok 经常拿不到用户
usermod -p "$(cat /root/.pw.hash)" steamos
rm -f /root/.pw.hash
echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
chmod 440 /etc/sudoers.d/10-wheel
# 服务：网络与 SSH 要能起来
systemctl enable NetworkManager >/dev/null 2>&1 || true
systemctl enable sshd >/dev/null 2>&1 || true
CHROOT

if [[ "$ENABLE_SSH" != 1 ]]; then
  rm -f "$ROOT/etc/systemd/system/multi-user.target.wants/sshd.service"
  rm -f "$ROOT/etc/systemd/system/sshd.service" 2>/dev/null || true
  log "SSH 未启用"
fi

# 首启停在 multi-user：先拿 TTY/SSH 日志，再手动起图形会话
if [[ "${DEBUG_BOOT:-1}" == 1 ]]; then
  ln -sfn /usr/lib/systemd/system/multi-user.target "$ROOT/etc/systemd/system/default.target"
  log "default.target → multi-user（调试期）"
fi

log "configure 完成"
