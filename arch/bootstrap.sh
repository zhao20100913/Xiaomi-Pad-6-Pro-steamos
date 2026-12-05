#!/usr/bin/env bash
# arch/bootstrap.sh —— 用 liuqin-linux-kit 的 Arch Linux ARM 配方在 arm64 runner 上
# 直接装配 rootfs（不经过 Devbox/Podman）：官方 rootfs 归档 → pacman → 软件包清单。
#
# 软件包清单来自 kit 的 build/rootfs/archlinuxarm-plasma.json，去掉只有 kit 本地
# 仓库才有的 liuqin-* 包与 paru，再补 steam/gamescope 需要的包（见 arch/packages.txt）。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
ROOT="${ROOT:-$WORK/tree}"
BASE_URL="${BASE_URL:-https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/os/multi/ArchLinuxARM-2026.08-aarch64-rootfs.tar.gz}"
BASE_SHA="${BASE_SHA:-42a4eeaa038994ffd31fa173256ef2f0ef511358eeb41b9ea1f8626391b9b319}"
MIRROR="${MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/archlinuxarm/\$arch/\$repo}"

require_root
need_cmd curl; need_cmd tar; need_cmd chroot
mkdir -p "$WORK/dl" "$OUT"

if [[ ! -s "$WORK/dl/arch-base.tar.gz" ]]; then
  log "下载 Arch Linux ARM 基础归档"
  curl -fL --retry 5 --retry-all-errors --retry-delay 5 -o "$WORK/dl/arch-base.tar.gz" "$BASE_URL"
fi
echo "$BASE_SHA  $WORK/dl/arch-base.tar.gz" | sha256sum -c -

log "解包到 $ROOT"
rm -rf "$ROOT"; mkdir -p "$ROOT"
tar -xzf "$WORK/dl/arch-base.tar.gz" -C "$ROOT" --numeric-owner
# 有的归档会多套一层目录
if [[ ! -d "$ROOT/etc" ]]; then
  inner=$(find "$ROOT" -maxdepth 1 -mindepth 1 -type d | head -1)
  [[ -n "$inner" && -d "$inner/etc" ]] && { shopt -s dotglob; mv "$inner"/* "$ROOT"/; shopt -u dotglob; rmdir "$inner"; }
fi
[[ -d "$ROOT/etc" ]] || die "解包后没有 etc（归档布局变了？）"

cleanup() {
  for m in dev/pts dev proc sys run; do
    mountpoint -q "$ROOT/$m" && umount -l "$ROOT/$m" 2>/dev/null || true
  done
  mountpoint -q "$ROOT" && umount -l "$ROOT" 2>/dev/null || true
}
trap cleanup EXIT

for m in dev dev/pts proc sys run; do
  mkdir -p "$ROOT/$m"
  mount --bind "/$m" "$ROOT/$m"
done
# libalpm 的 CheckSpace 要在 chroot 的挂载表里看到 / 本身，否则报
# "could not determine cachedir mount point" 并误判磁盘不足。
mount --bind "$ROOT" "$ROOT"
# 还要有 /etc/mtab，否则报 "could not open file: /etc/mtab" 再退一次。
ln -sfn /proc/mounts "$ROOT/etc/mtab"
# 双保险：容器/命名空间里的空间检查不可靠，直接关掉 CheckSpace。
sed -i 's/^CheckSpace/#CheckSpace/' "$ROOT/etc/pacman.conf"
# runner 上的 /etc/resolv.conf 常是 systemd-resolved 的符号链接，直接 cp 进 chroot
# 会拿到坏链接；写一份确定的 DNS 配置。
rm -f "$ROOT/etc/resolv.conf"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\nnameserver 223.5.5.5\n' > "$ROOT/etc/resolv.conf"

printf 'Server = %s\n' "$MIRROR" > "$ROOT/etc/pacman.d/mirrorlist"

log "初始化 pacman 密钥并升级基础系统"
chroot "$ROOT" /bin/bash -euo pipefail <<'CHROOT'
export LC_ALL=C
pacman-key --init
pacman-key --populate archlinuxarm
pacman -Sy --noconfirm --needed archlinuxarm-keyring
pacman -Su --noconfirm --overwrite='/etc/pacman.d/*'
CHROOT

log "安装软件包（$(wc -l < arch/packages.txt) 个）"
# shellcheck disable=SC2046
chroot "$ROOT" /bin/bash -euo pipefail -c "pacman -S --noconfirm --needed $(tr '\n' ' ' < arch/packages.txt)"

log "生成 locale"
chroot "$ROOT" /bin/bash -c 'sed -i "s/^#en_US.UTF-8/en_US.UTF-8/;s/^#zh_CN.UTF-8/zh_CN.UTF-8/" /etc/locale.gen; locale-gen' || true

# 把 pacman 缓存清掉，镜像小一点
rm -rf "$ROOT"/var/cache/pacman/pkg/* || true
log "Arch 基础系统完成（$(du -sh "$ROOT" | cut -f1)）"
