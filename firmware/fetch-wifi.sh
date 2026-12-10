#!/usr/bin/env bash
# firmware/fetch-wifi.sh —— 补 WCN6855（ath11k）固件。
#
# 上游 v0.6.0 的 /lib/firmware 里没有 ath11k 这一套，所以 Wi-Fi 起不来。
# 从 kernel.org 的 linux-firmware 取 WCN6855 hw2.0 四件，落到
# $WORK/liuqin/firmware/ath11k/WCN6855/，后续 initramfs 与 rootfs 都会带上。
#
# 注意：kit 还会用原厂 vendor 分区的 bd_m81.elf 当 board.bin；这里没有，
# 先用 linux-firmware 的 board-2.bin。若真机 ath11k 报 board 不匹配，
# 需要再从原厂 ROM 的 super.img 里取 bd_m81.elf。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
DEST="${DEST:-$WORK/liuqin/firmware}"
BASE="${WIFI_FW_BASE:-https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain/ath11k/WCN6855/hw2.0}"
OUT="$DEST/ath11k/WCN6855/hw2.0"

SHA_amss=e12b23ddc4b8d2d2a10a651a5d6fdcd00f60fcae884d2cf5dad17627211fcdfd
SHA_board=3a92de58509ee13d417241a6b17be446fa3b0fa938c4cbd8492b1be25ae0f4a7
SHA_m3=0c590881870d0e6e98fc7d393ce05690e09287933b1b535e935bf5d98b77713f
SHA_regdb=e1b774b1feda4cab01f5a26089124059539fc31544ac34129dce45c8ff26d645

mkdir -p "$OUT"
fetch_one() {
  local f="$1" want="$2"
  if [[ -s "$OUT/$f" ]] && echo "$want  $OUT/$f" | sha256sum -c --quiet - 2>/dev/null; then
    return 0
  fi
  log "下载 $f"
  curl -fL --retry 5 --retry-all-errors --retry-delay 5 -o "$OUT/$f.tmp" "$BASE/$f"
  echo "$want  $OUT/$f.tmp" | sha256sum -c -
  mv "$OUT/$f.tmp" "$OUT/$f"
}
fetch_one amss.bin "$SHA_amss"
fetch_one board-2.bin "$SHA_board"
fetch_one m3.bin "$SHA_m3"
fetch_one regdb.bin "$SHA_regdb"
chmod 0644 "$OUT"/*

# hw2.1 常常是指向 hw2.0 的软链；目录（如 nfa765）不要 cp。只复制普通文件。
copy_files() {
  local src="$1" dst="$2"
  mkdir -p "$dst"
  if [[ "$(readlink -f "$dst")" == "$(readlink -f "$src")" ]]; then
    log "跳过 $dst（与 $src 同一目录）"; return 0
  fi
  local f
  for f in "$src"/*; do
    [[ -f "$f" ]] || continue
    # hw2.1 常常是 hw2.0 的软链，同一个 inode 就别 cp 了（会报 are the same file）。
    [[ -e "$dst/$(basename "$f")" && "$f" -ef "$dst/$(basename "$f")" ]] && continue
    cp -f "$f" "$dst/" || true
  done
}
copy_files "$OUT" "$DEST/ath11k/WCN6855/hw2.1"
copy_files "$OUT" "$DEST/updates/ath11k/WCN6855/hw2.0"
copy_files "$OUT" "$DEST/updates/ath11k/WCN6855/hw2.1"

for f in regulatory.db regulatory.db.p7s; do
  [[ -s "$DEST/$f" ]] || warn "缺少 $f（应来自上游 v0.6.0 底包）"
done

log "WCN6855 固件就绪: $(du -sh "$DEST/ath11k" | cut -f1)"
