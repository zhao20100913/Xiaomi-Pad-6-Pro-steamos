#!/usr/bin/env bash
# bundle/make-boot.sh —— 出 kit 安装器认的 boot.img：
#   initramfs 里带 etc/liuqin-storage-mode / root-profile / native-root.contract /
#   multiboot / boot-target 帮助脚本 / filesystems，init 按安装器写入的 PARTUUID 挂根。
#
# 依赖：$KERNEL_DIR（Image、liuqin.dtb）、$OUT/bundle/native-root.contract、kit 源码里的
# device/boot/boot-target-v1.sh；内核 DTB 仍需 kit/make-dtb.sh 先做成 ABL 版本。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
KIT_DIR="${KIT_DIR:-$WORK/kit-src}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BOOT_TEMPLATE_URL="${BOOT_TEMPLATE_URL:-https://github.com/yzddmr6/xiaomipad-6pro-mainline/releases/download/v0.6.0/boot.img}"

need_cmd cpio; need_cmd gzip; need_cmd python3
# 安装器会往 ramdisk 里注入 etc/liuqin-boot-target 绑定；手工刷的救援 boot 没有它，
# bundle/init 会退回按 PARTNAME=linux_root / LABEL=LIUQIN_ROOT 找根，所以 contract 可选。
if [[ -r "$OUT/bundle/native-root.contract" ]]; then
  HAVE_CONTRACT=1
else
  HAVE_CONTRACT=0
  warn "没有 native-root.contract，按 PARTNAME/LABEL 找根"
fi
[[ -r "$KIT_DIR/device/boot/boot-target-v1.sh" ]] || die "缺少 kit 的 boot-target-v1.sh"
[[ -r "$OUT/liuqin-abl.dtb" ]] || die "缺少 ABL DTB（先跑 kit/make-dtb.sh）"

IB="$WORK/bundle-initramfs"
rm -rf "$IB"
mkdir -p "$IB"/{bin,sbin,proc,sys,dev,newroot,run,tmp,lib/firmware,etc,usr/lib/liuqin}

cp "$WORK/boot/busybox/usr/bin/busybox" "$IB/bin/busybox" 2>/dev/null || die "先跑 kit/make-initramfs.sh 取静态 busybox"
chmod 755 "$IB/bin/busybox"
for link in sh ash grep cat ls mkdir mount umount switch_root sleep dmesg blkid dirname basename \
            ln sed awk cut head tail stat sync echo printf; do ln -sf busybox "$IB/bin/$link"; done
cp "$ROOT/bundle/init" "$IB/init"; chmod 755 "$IB/init"

# 接口文件
printf 'persistent\n'      > "$IB/etc/liuqin-storage-mode"
printf 'native-updatable\n' > "$IB/etc/liuqin-root-profile"
printf '1\n'               > "$IB/etc/liuqin-multiboot"
printf 'ext4\n'            > "$IB/etc/liuqin-filesystems"
[[ "$HAVE_CONTRACT" == 1 ]] && install -m 0644 "$OUT/bundle/native-root.contract" "$IB/etc/liuqin-native-root.contract"
install -m 0644 "$KIT_DIR/device/boot/boot-target-v1.sh" "$IB/usr/lib/liuqin/boot-target-v1.sh"
chmod 0755 "$IB/usr/lib/liuqin/boot-target-v1.sh"

# 早探测固件（与 kit 的 initramfs 同一批）
FW="$WORK/liuqin/firmware"
if [[ -d "$FW" ]]; then
  for rel in qcom/sm8475 ath11k/WCN6855 novatek qca regulatory; do
    [[ -e "$FW/$rel" ]] || continue
    mkdir -p "$IB/lib/firmware/$(dirname "$rel")"
    cp -a "$FW/$rel" "$IB/lib/firmware/$(dirname "$rel")/" 2>/dev/null \
      || warn "部分固件不可读（跳过）: $rel"
  done
  for f in qcom/a730_zap.mbn qcom/a730_sqe.fw qcom/gmu_gen70000.bin regulatory.db regulatory.db.p7s; do
    [[ -e "$FW/$f" ]] && { mkdir -p "$IB/lib/firmware/$(dirname "$f")"; cp -a "$FW/$f" "$IB/lib/firmware/$f" 2>/dev/null || true; }
  done
  log "initramfs 固件: $(du -sh "$IB/lib/firmware" | cut -f1)"
fi

( cd "$IB" && find . -print0 | cpio --null -o -H newc --reproducible 2>/dev/null | gzip -9 ) \
  > "$OUT/bundle/initramfs-bundle.cpio.gz"

if [[ ! -s "$WORK/boot/upstream-boot.img" ]]; then
  curl -fL --retry 3 -o "$WORK/boot/upstream-boot.img" "$BOOT_TEMPLATE_URL"
fi

python3 "$ROOT/kit/pack-boot.py" \
  --orig "$WORK/boot/upstream-boot.img" \
  --kernel "$KERNEL_DIR/Image" \
  --dtb "$OUT/liuqin-abl.dtb" \
  --ramdisk "$OUT/bundle/initramfs-bundle.cpio.gz" \
  --output "$OUT/bundle/boot.img"

ls -lh "$OUT/bundle/boot.img"
sha256sum "$OUT/bundle/boot.img" | tee "$OUT/bundle/boot.img.sha256"
log "bundle boot.img 完成"
