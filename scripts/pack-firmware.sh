#!/usr/bin/env bash
# scripts/pack-firmware.sh —— 只把 liuqin 要用的固件打进 firmware.tar.zst。
#
# 为什么不能整包打：上游 v0.6.0 底包的 /lib/firmware 是 912 MiB，而 FydeOS 的
# ROOT-A 只有 2.59 GiB、实测只剩 560 MiB（chroma-probe 48579454064），
# 整包解包必炸 "No space left on device"（chromaos-build 48576180461）。
# ChromaOS 只用到 Adreno 730、sm8475 的 DSP、WCN6855、QCA BT、novatek 触控、法规库。
#
# 底包里 ath11k/WCN6855/hw2.0/nfa765 这类条目权限是 0000，非 root 读不了，
# 所以按白名单 + 只收可读文件来挑，别让 tar 卡在 EACCES 上。
#
# 用法： pack-firmware.sh <固件池目录> <输出 firmware.tar.zst>
# 环境： PATHS="a b c" 覆盖白名单；DRY_LIST=1 只报体积不打包。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

SRC="${1:?用法: pack-firmware.sh <固件池目录> <输出文件>}"
OUT="${2:?用法: pack-firmware.sh <固件池目录> <输出文件>}"
[[ -d "$SRC" ]] || die "固件池不存在: $SRC"

# GPU / DSP / WLAN / BT / 触控 / 法规库。顺序无所谓。
DEFAULT_PATHS="qcom/sm8475 qcom/sm8450 qcom/a730_zap.mbn qcom/a730_zap.mdt
qcom/a730_sqe.fw qcom/a730_sqe.mdt qcom/a730_gmu.bin qcom/gmu_gen70000.bin
qcom/vpu updates/qcom/vpu cirrus
ath11k/WCN6855 updates/ath11k qca qca6490 novatek regulatory.db regulatory.db.p7s"
PATHS="${PATHS:-$DEFAULT_PATHS}"

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
list="$workdir/files.txt"
: > "$list"

total_kb=0
for p in $PATHS; do
  if [[ -e "$SRC/$p" ]]; then
    n=$(find "$SRC/$p" -type f 2>/dev/null | wc -l || true)
    sz=$(du -sk "$SRC/$p" 2>/dev/null | cut -f1 || true)
    sz=${sz:-0}
    total_kb=$((total_kb + sz))
    log "  + $p（$n 个文件，约 $((sz / 1024)) MiB）"
  else
    warn "白名单里没有: $p"
  fi
done

# 一次 find 出所有可读文件（相对 $SRC 的路径），权限 0000 的直接跳过。
expr=()
for p in $PATHS; do
  expr+=( -o -path "$SRC/$p" -o -path "$SRC/$p/*" )
done
find "$SRC" \( "${expr[@]:1}" \) -type f -readable -printf '%P\n' 2>/dev/null \
  | LC_ALL=C sort > "$list" || true
count=$(wc -l < "$list")
[[ "$count" -gt 0 ]] || die "白名单没匹配到任何可读文件（固件池布局变了？）"
log "白名单合计 $((total_kb / 1024)) MiB，可读文件 $count 个"

if [[ "${DRY_LIST:-0}" == "1" ]]; then
  log "DRY_LIST=1，不打包"
  exit 0
fi

mkdir -p "$(dirname "$OUT")"
log "打包 → $OUT"
# --ignore-failed-read：运行时权限再变动也不会让整条流水线挂掉。
tar -C "$SRC" --ignore-failed-read -cf - -T "$list" | zstd -T0 -19 -o "$OUT"
ls -lh "$OUT"

# 关键固件必须真的在包里，否则真机是「没显示/没网」而不是构建失败。
zstd -dc "$OUT" | tar -tf - > "$workdir/packed.txt" 2>/dev/null || true
for must in qcom/sm8475/liuqin/a730_zap.mbn qcom/sm8475/liuqin/adsp.mbn \
            ath11k/WCN6855/hw2.0/amss.bin novatek/liuqin/novatek_nt36532_m81_fw_csot.bin; do
  if grep -qx "$must" "$workdir/packed.txt"; then
    log "固件 OK: $must"
  else
    warn "包里没有 $must"
  fi
done
log "包内共 $(wc -l < "$workdir/packed.txt") 个条目"
