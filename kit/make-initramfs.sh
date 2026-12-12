#!/usr/bin/env bash
# kit/make-initramfs.sh —— 最小 initramfs：静态 busybox + kit/init + 早探测固件。
#
# 为什么带固件：liuqin-linux-kit 的内核把 DRM/MSM、ath11k、BT、触控、三个
# PAS remoteproc 都编进内核（=y），它们在 /init 运行期间就会 request_firmware。
# 只把固件放在 rootfs 里，设备探测已经失败过了 —— 这正是 kit 的
# build-initramfs.sh 把同一批固件塞进 initramfs 的原因。
#
# 输入：$WORK/liuqin/firmware（从上游 v0.6.0 底包抠出的 /lib/firmware）
# 输出：$OUT/initramfs-kit.cpio.gz
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUSYBOX_URL="${BUSYBOX_URL:-http://ports.ubuntu.com/pool/main/b/busybox/busybox-static_1.36.1-6ubuntu3.1_arm64.deb}"
BUSYBOX_SHA="${BUSYBOX_SHA:-d96535e0402c011e0ee43449799df2f4504d44b842e4f2b3a6cbc845508eaafc}"
BIN_SHA="${BIN_SHA:-52151e7f322f926b64049cdaa1410dc3ea6485525e0624b05813791c219ae933}"

need_cmd cpio; need_cmd gzip; need_cmd curl
mkdir -p "$WORK/boot" "$OUT"

if [[ ! -x "$WORK/boot/busybox/usr/bin/busybox" ]]; then
  log "下载静态 busybox（ubuntu ports）"
  curl -fL --retry 3 -o "$WORK/boot/busybox.deb" "$BUSYBOX_URL"
  echo "$BUSYBOX_SHA  $WORK/boot/busybox.deb" | sha256sum -c -
  rm -rf "$WORK/boot/busybox"; mkdir -p "$WORK/boot/busybox"
  dpkg-deb -x "$WORK/boot/busybox.deb" "$WORK/boot/busybox"
  echo "$BIN_SHA  $WORK/boot/busybox/usr/bin/busybox" | sha256sum -c -
fi

IR="$WORK/boot/initramfs-kit"
rm -rf "$IR"
mkdir -p "$IR"/{bin,sbin,proc,sys,dev,newroot,run,tmp,lib/firmware}

cp "$WORK/boot/busybox/usr/bin/busybox" "$IR/bin/busybox"
chmod 755 "$IR/bin/busybox"
for link in sh ash grep cat ls mkdir mount umount switch_root sleep dmesg blkid dirname basename \
            ln lsmod modprobe insmod sed awk cut head tail stat sync echo printf; do
  ln -sf busybox "$IR/bin/$link"
done
ln -sf ../bin/busybox "$IR/sbin/init"
cp "$ROOT/kit/init" "$IR/init"; chmod 755 "$IR/init"

# 早探测固件：只带 kit 内核在 switch_root 前会请求的几组。
FW="$WORK/liuqin/firmware"
if [[ -d "$FW" ]]; then
  copy_fw() {
    local rel="$1"
    [[ -e "$FW/$rel" ]] || return 0
    mkdir -p "$IR/lib/firmware/$(dirname "$rel")"
    cp -a "$FW/$rel" "$IR/lib/firmware/$rel" 2>/dev/null || warn "跳过着用不了的固件: $rel"
  }
  # GPU / DSP / 触控 / WLAN / BT / 法规库
  for rel in \
      qcom/sm8475 qcom/a730_zap.mbn qcom/a730_sqe.fw qcom/a730_gmu.bin qcom/gmu_gen70000.bin \
      qcom/a730_zap.mdt qcom/a730_sqe.mdt \
      ath11k/WCN6855 ath11k/QCA6390 \
      novatek qca regulatory; do
    if [[ -d "$FW/$rel" ]]; then
      mkdir -p "$IR/lib/firmware/$(dirname "$rel")"
      cp -a "$FW/$rel" "$IR/lib/firmware/$(dirname "$rel")/" 2>/dev/null \
        || warn "部分固件不可读（跳过）: $rel"
    else
      copy_fw "$rel"
    fi
  done
  # regulatory 在底包顶层，不在 regulatory/ 目录里
  for f in regulatory.db regulatory.db.p7s; do
    if [[ -s "$FW/$f" ]]; then
      mkdir -p "$IR/lib/firmware"
      cp -a "$FW/$f" "$IR/lib/firmware/$f" 2>/dev/null || true
    fi
  done
  # 底包里个别目录权限是 0000，cp -a 会原样带进来；放开读，别把 cpio 卡死。
  chmod -R a+rX "$IR/lib/firmware" 2>/dev/null || true
  for extra in qcom/sm8475/liuqin/a730_zap.mbn qcom/sm8475/liuqin/adsp.mbn ath11k/WCN6855/hw2.0/amss.bin; do
    [[ -e "$IR/lib/firmware/$extra" ]] || warn "initramfs 里没有 $extra"
  done
  log "initramfs 固件: $(du -sh "$IR/lib/firmware" | cut -f1)"
else
  warn "没有 $FW —— initramfs 不带固件，GPU/WLAN/BT/触控可能起不来"
fi

log "打包 cpio.gz（可复现：固定 mtime/uid/gid）"
( cd "$IR" && find . -print0 | cpio --null -o -H newc --reproducible 2>/dev/null | gzip -9 ) \
  > "$OUT/initramfs-kit.cpio.gz"

ls -lh "$OUT/initramfs-kit.cpio.gz"
log "完成"
