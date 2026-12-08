#!/usr/bin/env bash
# Aluminium GSI → 小米平板 6 Pro（liuqin）
# 前置：平板已解锁、能进 fastbootd；system 是 super 里的动态分区。
set -euo pipefail
GSI=${1:-system.sparse.img}
# 分卷合并（Release 单文件上限 2 GB）
if [ ! -f "$GSI" ] && ls system.sparse.img.part-* >/dev/null 2>&1; then
  cat system.sparse.img.part-* > system.sparse.img
  GSI=system.sparse.img
fi
sha256sum -c system.sparse.img.sha256 2>/dev/null || true

fastboot devices
fastboot reboot fastboot
sleep 8
fastboot getvar is-userspace     # 必须是 yes

# 动态分区：先删再刷，避免 "not enough space to resize"
fastboot delete-logical-partition system_a || true
fastboot flash system "$GSI"
fastboot -w
fastboot reboot
