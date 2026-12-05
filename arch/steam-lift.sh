#!/usr/bin/env bash
# arch/steam-lift.sh —— 把 Valve 的 arm64 Steam 客户端从 Steam Frame 镜像里搬到
# Arch rootfs。
#
# 为什么这么干：aarch64 的官方仓库没有 steam 包（Arch Linux ARM 的 steam 只有
# x86_64 版），Valve 唯一的 arm64 客户端就在 Steam Frame 的 rootfs 里。
# 这不是“干净”的 pacman 包，属于把厂商用户态嫁接进 Arch，风险记在 docs/status.md。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
ROOT="${ROOT:-$WORK/tree}"
MNT="$WORK/frame"
ROOTFS="$OUT/rootfs.frame"

require_root
need_cmd rsync; need_cmd mount
[[ -f "$ROOTFS" ]] || die "缺少 $ROOTFS（先跑 scripts/fetch-frame.sh）"

mkdir -p "$MNT"
umount "$MNT" 2>/dev/null || true
mount -o loop,ro,subvolid=5 "$ROOTFS" "$MNT" || die "挂载 Frame rootfs 失败"
trap 'umount "$MNT" 2>/dev/null || true' EXIT

# 根子卷可能是顶层或一层子目录
SRC="$MNT"
if [[ ! -d "$MNT/usr" ]]; then
  for d in "$MNT"/*/; do
    [[ -d "${d}usr" ]] && { SRC="${d%/}"; break; }
  done
fi
[[ -d "$SRC/usr" ]] || die "Frame rootfs 里找不到 usr"

copy_path() {
  local rel="$1"
  [[ -e "$SRC/$rel" ]] || { log "跳过（底包没有）: $rel"; return 0; }
  mkdir -p "$ROOT/$(dirname "$rel")"
  rsync -aHA --numeric-ids "$SRC/$rel" "$ROOT/$(dirname "$rel")/"
  log "已复制: $rel"
}

log "搬 Valve Steam 客户端"
copy_path usr/lib/steam
copy_path usr/bin/steam
copy_path usr/share/steam
copy_path usr/lib/steamos
copy_path usr/share/steamos
copy_path usr/bin/start-gamescope-session
copy_path usr/bin/steamos-session-select
copy_path usr/bin/gamescopereaper

umount "$MNT"
trap - EXIT

log "写 gamescope 会话入口"
mkdir -p "$ROOT/usr/bin" "$ROOT/usr/share/applications" "$ROOT/usr/share/wayland-sessions"
cat > "$ROOT/usr/bin/liuqin-steam-session" <<'EOF'
#!/bin/sh
# 最简单的一层：gamescope 包住 Steam 的 Game Mode 界面。
# 显示/输入参数先留默认，真机上按 dmesg 再调。
exec gamescope -W 2880 -H 1800 -w 1440 -h 900 -f -- steam -gamepadui "$@"
EOF
chmod 755 "$ROOT/usr/bin/liuqin-steam-session"
cat > "$ROOT/usr/share/wayland-sessions/steam.desktop" <<'EOF'
[Desktop Entry]
Name=Steam (gamescope)
Comment=Steam Game Mode through gamescope
Exec=/usr/bin/liuqin-steam-session
Type=Application
DesktopNames=gamescope
EOF
cat > "$ROOT/usr/share/applications/steam.desktop" <<'EOF'
[Desktop Entry]
Name=Steam
Comment=Valve Steam client (arm64, lifted from Steam Frame)
Exec=/usr/bin/steam
Icon=steam
Terminal=false
Type=Application
Categories=Game;
EOF
log "Steam 嫁接完成"
