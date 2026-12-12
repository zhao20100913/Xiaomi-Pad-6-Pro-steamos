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

log "模块树诊断：$(du -sh "$M" | cut -f1)，$(find "$M" -type f | wc -l) 个文件"
for d in "$M/$REL"/*; do
  [[ -e "$d" || -L "$d" ]] || continue
  if [[ -L "$d" ]]; then
    log "  $(basename "$d"): 软链 → $(readlink "$d")"
  else
    log "  $(basename "$d"): $(du -sh "$d" | cut -f1)，$(find "$d" -type f 2>/dev/null | wc -l) 个文件"
  fi
done

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/usr/lib/modules"
# build/source 是内核源码树的入口（有时是软链、有时是实体目录）。实体目录会有
# 十万级头文件，把 modules.tar 撑到 GB 级、manifest 超过契约的 4 MiB 上限。
cp -a "$M/." "$STAGE/usr/lib/modules/"
rm -rf "$STAGE/usr/lib/modules/$REL/build" "$STAGE/usr/lib/modules/$REL/source"
# 别把已有的包文件也塞进 tar（重复层）
rm -f "$STAGE/usr/lib/modules/modules.tar" \
      "$STAGE/usr/lib/modules/modules.manifest" \
      "$STAGE/usr/lib/modules/kernel.release" \
      "$STAGE/usr/lib/modules/kernel.commit" \
      "$STAGE/usr/lib/modules/kernel.build.json"

# 契约要求 0755 目录 / 0644 文件
find "$STAGE/usr/lib/modules" -type d -exec chmod 0755 {} +
find "$STAGE/usr/lib/modules" -type f -exec chmod 0644 {} +

# 契约上限：modules.manifest ≤ 4 MiB，且必须和装进树里的文件逐一对上，
# 所以登记「清洗后 STAGE 里的全部文件」而不是只挑 .ko。
( cd "$STAGE" && find usr/lib/modules -type f -print0 \
    | LC_ALL=C sort -z | xargs -0 sha256sum ) > "$M/modules.manifest"
log "manifest: $(wc -l < "$M/modules.manifest") 条，$(du -h "$M/modules.manifest" | cut -f1)"
tar -C "$STAGE" --sort=name --mtime='@0' --owner=0 --group=0 --numeric-owner \
  -cf "$M/modules.tar" usr/lib/modules

if [[ -f "$KERNEL_DIR/kernel.release" ]]; then
  cp "$KERNEL_DIR/kernel.release" "$M/kernel.release"
else
  printf '%s\n' "$REL" > "$M/kernel.release"
fi

log "补齐完成：$(du -sh "$M/modules.tar" | cut -f1) tar / $(wc -l < "$M/modules.manifest") 条 manifest"
