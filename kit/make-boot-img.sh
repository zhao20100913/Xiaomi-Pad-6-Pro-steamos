#!/usr/bin/env bash
# kit/make-boot-img.sh —— 用 liuqin-linux-kit 的内核/DTB + 我们的 initramfs 出 boot.img。
#
# 产物：$OUT/boot-steamos-kit.img
#   kernel : kit 构建的 Image（Linux 7.3.6 + 板级适配），gzip
#   dtb    : kit 构建的 sm8475-xiaomi-liuqin.dtb
#   cmdline: 写在 DTB 的 /chosen/bootargs（kit 的 native-bootargs），头部留空
#   ramdisk: kit/make-initramfs.sh 的 cpio.gz
#
# 头部模板取上游 v0.6.0 boot.img：地址字段/page size 已在 liuqin 真机验证。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOOT_TEMPLATE_URL="${BOOT_TEMPLATE_URL:-https://github.com/yzddmr6/xiaomipad-6pro-mainline/releases/download/v0.6.0/boot.img}"

need_cmd python3; need_cmd gzip
mkdir -p "$OUT" "$WORK/boot"

IMAGE="$KERNEL_DIR/Image"
DTB="$OUT/liuqin-abl.dtb"
[[ -r "$IMAGE" ]] || die "缺少内核 Image: $IMAGE"
[[ -r "$DTB" ]] || die "缺少 ABL DTB（先跑 kit/make-dtb.sh）: $DTB"
[[ -r "$OUT/initramfs-kit.cpio.gz" ]] || die "缺少 initramfs（先跑 kit/make-initramfs.sh）"

if [[ ! -s "$WORK/boot/upstream-boot.img" ]]; then
  log "下载头部模板：上游 v0.6.0 boot.img"
  curl -fL --retry 3 -o "$WORK/boot/upstream-boot.img" "$BOOT_TEMPLATE_URL"
fi

log "打包 boot.img（kit 内核 + kit DTB + 我们的 initramfs）"
python3 "$ROOT/kit/pack-boot.py" \
  --orig "$WORK/boot/upstream-boot.img" \
  --kernel "$IMAGE" \
  --dtb "$DTB" \
  --ramdisk "$OUT/initramfs-kit.cpio.gz" \
  --output "$OUT/boot-steamos-kit.img"

ls -lh "$OUT/boot-steamos-kit.img"
sha256sum "$OUT/boot-steamos-kit.img" | tee "$OUT/boot-steamos-kit.img.sha256"
log "完成"
