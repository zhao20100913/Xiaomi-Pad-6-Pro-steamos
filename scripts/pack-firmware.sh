#!/usr/bin/env bash
# scripts/pack-firmware.sh —— 只把 liuqin 要用的固件打进 firmware.tar.zst。
#
# 为什么不能整包打：上游 v0.6.0 底包的 /lib/firmware 有 905 MiB（5961 个文件），
# 而 FydeOS 的 ROOT-A 分区塞不进去 —— chroma-build.py 解包时 tar 报
# "No space left on device"（run 48576180445/48576180461）。
# ChromaOS 只需要 Adreno 730、sm8475 的 DSP、WCN6855、QCA BT、novatek 触控和法规库。
#
# 用法： pack-firmware.sh <固件池目录> <输出 firmware.tar.zst>
# 环境： PATHS="a b c" 可覆盖白名单；DRY_LIST=1 只列清单和体积。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

SRC="${1:?用法: pack-firmware.sh <固件池目录> <输出文件>}"
OUT="${2:?用法: pack-firmware.sh <固件池目录> <输出文件>}"
[[ -d "$SRC" ]] || die "固件池不存在: $SRC"

# 顺序无所谓，但都必须在：GPU / DSP / WLAN / BT / 触控 / 法规库 / 音频拓扑。
DEFAULT_PATHS="qcom/sm8475 qcom/sm8450 qcom/a730_zap.mbn qcom/a730_zap.mdt
qcom/a730_sqe.fw qcom/a730_sqe.mdt qcom/a730_gmu.bin qcom/gmu_gen70000.bin
ath11k/WCN6855 qca qca6490 novatek regulatory.db regulatory.db.p7s"
PATHS="${PATHS:-$DEFAULT_PATHS}"

list="$(mktemp)"
trap 'rm -f "$list"' EXIT

total=0
while read -r p; do
  [[ -n "$p" ]] || continue
  if [[ -e "$SRC/$p" ]]; then
    n=$(find "$SRC/$p" -type f 2>/dev/null | wc -l)
    sz=$(du -sk "$SRC/$p" 2>/dev/null | cut -f1)
    printf '%s\n' "$p" >> "$list"
    total=$((total + sz))
    log "  + $p（$n 个文件，$((sz / 1024)) MiB）"
  else
    warn "白名单里没有: $p"
  fi
done <<< "$PATHS"

[[ -s "$list" ]] || die "白名单没匹配到任何东西（固件池布局变了？）"
log "白名单合计约 $((total / 1024)) MiB"

if [[ "${DRY_LIST:-0}" == "1" ]]; then
  log "DRY_LIST=1，不打包"
  exit 0
fi

mkdir -p "$(dirname "$OUT")"
log "打包 → $OUT"
tar -C "$SRC" -cf - -T "$list" | zstd -T0 -19 -o "$OUT"
ls -lh "$OUT"

# 关键固件必须真的在包里，否则真机起来是「没显示/没网」而不是构建失败。
zstd -dc "$OUT" | tar -tf - > "$list" 2>/dev/null || true
for must in qcom/sm8475/liuqin/a730_zap.mbn qcom/sm8475/liuqin/adsp.mbn \
            ath11k/WCN6855/hw2.0/amss.bin; do
  if grep -qx "$must" "$list"; then
    log "固件 OK: $must"
  else
    warn "包里没有 $must"
  fi
done
log "包内共 $(wc -l < "$list") 个条目"
