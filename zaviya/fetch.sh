#!/usr/bin/env bash
# zaviya/fetch.sh —— 从 Zaviya 的 sm8550 整卡镜像里取出 rootfs 分区。
#
# 镜像布局（1.5.0，sm8550）：
#   MBR: p1 FAT 512 MiB（ABL 用的 Android boot image）
#        p2 ext4 14.1 GiB（root，SteamOS ARM）
#        p3 ext4 3.4 GiB（home）
# 只取 p2：内核/引导我们用 kit 的，home 由安装器后期建。
#
# 流式：zstd -dc | dd 直接切分区，不落 18 GB 整卡镜像。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
ZAVIYA_BASE="${ZAVIYA_BASE:-https://downloads.zaviyaos.workers.dev/1.5}"
ZAVIYA_IMAGE="${ZAVIYA_IMAGE:-zaviya-sm8550-1.5.0.img.zst}"
PART_START="${PART_START:-1050624}"      # p2 起始扇区
PART_SECTORS="${PART_SECTORS:-29472768}" # p2 扇区数（End 30523391 - Start 1050624 + 1）

mkdir -p "$WORK/dl" "$OUT"

if [[ ! -s "$WORK/dl/$ZAVIYA_IMAGE" ]]; then
  log "下载 $ZAVIYA_IMAGE（支持断点续传）"
  for i in $(seq 1 40); do
    if curl -fL -C - --retry 3 --retry-delay 5 --connect-timeout 30 --max-time 3600 \
         -o "$WORK/dl/$ZAVIYA_IMAGE" "$ZAVIYA_BASE/$ZAVIYA_IMAGE"; then break; fi
    echo "第 $i 次中断，续传中（$(stat -c %s "$WORK/dl/$ZAVIYA_IMAGE" 2>/dev/null || echo 0) 字节）"
    sleep 5
  done
fi
ls -lh "$WORK/dl/$ZAVIYA_IMAGE"

log "校验 SHA256SUMS（如果源提供）"
if curl -fsSL --retry 2 -o "$WORK/dl/SHA256SUMS" "$ZAVIYA_BASE/SHA256SUMS"; then
  if grep -q "$ZAVIYA_IMAGE" "$WORK/dl/SHA256SUMS"; then
    ( cd "$WORK/dl" && grep " $ZAVIYA_IMAGE\$" SHA256SUMS | sha256sum -c - ) || die "镜像校验失败"
  else
    warn "SHA256SUMS 里没有 $ZAVIYA_IMAGE，跳过"
  fi
fi

ROOTFS="$OUT/zaviya-rootfs.ext4"
log "流式切出 root 分区：start=$PART_START sectors=$PART_SECTORS"
rm -f "$ROOTFS"
# dd 读够 count 就先退出，zstd 会拿到 SIGPIPE —— 只看 dd 自己的状态
set +e +o pipefail
zstd -dc "$WORK/dl/$ZAVIYA_IMAGE" \
  | dd of="$ROOTFS" bs=512 skip="$PART_START" count="$PART_SECTORS" conv=sparse status=none
RC=${PIPESTATUS[1]}
set -e -o pipefail
[[ "$RC" -eq 0 ]] || die "切分区失败（dd rc=$RC）"
[[ -s "$ROOTFS" ]] || die "切分区失败"
[[ "$(stat -c %s "$ROOTFS")" -ge $((PART_SECTORS * 512)) ]] || die "输出大小不足"

FSTYPE="$(blkid -o value -s TYPE "$ROOTFS" 2>/dev/null || true)"
log "root 分区文件系统: ${FSTYPE:-未知}"
[[ "$FSTYPE" == ext4 ]] || die "p2 不是 ext4（识别为 '${FSTYPE}'）"
ls -lh "$ROOTFS"
log "完成"
