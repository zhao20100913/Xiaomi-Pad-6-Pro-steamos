#!/usr/bin/env bash
# scripts/normalize-modules.sh —— 把 kernel-out 的模块产物补成 kit 的包格式。
#
# steamos-kit 的 kernel job 产出的是 modules/{modules.tar,modules.manifest,kernel.release,…}；
# kernel-direct（不走 Devbox 的那条）只给 modules/<release>/ 目录树。
# bundle/prepare.sh 和安装器契约都按前者找文件，所以这里就地补齐：
#   modules.tar        成员 usr/lib/modules/<rel>/…
#   modules.manifest   find usr/lib/modules -type f | sort | xargs sha256sum
#   kernel.release     从 kernel-out/kernel.release 复制进 modules/
# 已经是 kit 布局的（modules.tar 存在）就什么都不做。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
M="$KERNEL_DIR/modules"

[[ -d "$M" ]] || die "没有模块目录: $M"

if [[ -f "$M/modules.tar" && -f "$M/modules.manifest" && -f "$M/kernel.release" ]]; then
  log "模块包已是 kit 布局，跳过"
  exit 0
fi

REL=""
for d in "$M"/*/; do
  [[ -d "$d" ]] || continue
  REL="$(basename "$d")"
  break
done
[[ -n "$REL" ]] || die "模块目录里没有 <kernel.release>/ 子目录"
log "模块 release: $REL"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/usr/lib/modules"
cp -a "$M/." "$STAGE/usr/lib/modules/"
# 别把已有的包文件也塞进 tar（重复层）
rm -f "$STAGE/usr/lib/modules/modules.tar" \
      "$STAGE/usr/lib/modules/modules.manifest" \
      "$STAGE/usr/lib/modules/kernel.release" \
      "$STAGE/usr/lib/modules/kernel.commit" \
      "$STAGE/usr/lib/modules/kernel.build.json"

# 契约要求 0755 目录 / 0644 文件
find "$STAGE/usr/lib/modules" -type d -exec chmod 0755 {} +
find "$STAGE/usr/lib/modules" -type f -exec chmod 0644 {} +

( cd "$STAGE" && find usr/lib/modules -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum ) \
  > "$M/modules.manifest"
tar -C "$STAGE" --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
  -cf "$M/modules.tar" usr/lib/modules

if [[ -f "$KERNEL_DIR/kernel.release" ]]; then
  cp "$KERNEL_DIR/kernel.release" "$M/kernel.release"
else
  printf '%s\n' "$REL" > "$M/kernel.release"
fi

log "补齐完成：$(du -sh "$M/modules.tar" | cut -f1) tar / $(wc -l < "$M/modules.manifest") 条 manifest"
