#!/usr/bin/env bash
# kit/make-dtb.sh —— 把 kit 内核编出的 DTB 变成 ABL 愿意启动的 DTB。
#
# 为什么不能直接用内核的 dtb（liuqin-linux-kit 的 build-bootimg.sh 逐条验证过）：
#   1. 内核读的是 /chosen/bootargs，不是 boot 头部的 cmdline —— 要把 kit 的
#      native-bootargs 写进 DT；
#   2. ABL 会拿它自己的 DTBO 往这个 DTB 上套，套不上就拒绝启动。mainline DTB 没有
#      __symbols__，所以要把 stock 覆盖层引用的标签全部导出到一个惰性 sink 节点；
#   3. ABL 通过 qcom,msm-id / qcom,board-id / xiaomi,miboard-id 选 DTB，缺了就找不到。
#
# 符号表来源：上游 v0.6.0 的 boot.img 里的 DTB（它已经带了 1781 个 sink 符号，
# 与 kit 期望的并集一致），不需要下载 7 GB 原厂 ROM。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/out}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
UPSTREAM_BOOT="${UPSTREAM_BOOT:-$WORK/boot/upstream-boot.img}"
BOOT_TEMPLATE_URL="${BOOT_TEMPLATE_URL:-https://github.com/yzddmr6/xiaomipad-6pro-mainline/releases/download/v0.6.0/boot.img}"
# 默认写 kit 自己的 bootargs；ChromaOS 那条 ABL 路线要换成它自己的 cmdline。
BOOTARGS_FILE="${BOOTARGS_FILE:-$ROOT/kit/native-bootargs.txt}"

need_cmd dtc; need_cmd fdtoverlay; need_cmd python3
for c in dtc fdtoverlay; do command -v "$c" >/dev/null || die "缺少 $c（apt install device-tree-compiler）"; done

mkdir -p "$OUT" "$WORK/boot" "$WORK/dtb"

RAW="$KERNEL_DIR/liuqin.dtb"
[[ -r "$RAW" ]] || die "缺少内核 DTB: $RAW"

if [[ ! -s "$UPSTREAM_BOOT" ]]; then
  log "下载上游 v0.6.0 boot.img（取 DTB 符号表 + 头部模板）"
  curl -fL --retry 3 -o "$UPSTREAM_BOOT" "$BOOT_TEMPLATE_URL"
fi

log "拆出上游 DTB"
python3 - "$UPSTREAM_BOOT" "$WORK/boot/upstream.dtb" <<'PY'
import struct, sys
data = open(sys.argv[1], 'rb').read()
assert data[:8] == b'ANDROID!', 'not a boot image'
page = struct.unpack_from('<I', data, 36)[0]
sizes = [struct.unpack_from('<I', data, o)[0] for o in (8, 16, 24, 1632, 1648)]
offsets = []
off = page
for size in sizes:
    offsets.append(off)
    off += (size + page - 1) // page * page
dtb = data[offsets[4]:offsets[4] + sizes[4]]
assert dtb[:4] == b'\xd0\x0d\xfe\xed', 'no dtb in template'
open(sys.argv[2], 'wb').write(dtb)
print(f'upstream dtb: {len(dtb)} bytes at {offsets[4]}')
PY

log "1/4 生成 cmdline 覆盖层（/chosen/bootargs）"
python3 - "$BOOTARGS_FILE" "$WORK/dtb/cmdline-overlay.dts" <<'PY'
import json, sys
from pathlib import Path
cmd = Path(sys.argv[1]).read_text().strip()
Path(sys.argv[2]).write_text(
    '/dts-v1/;\n/plugin/;\n/ { fragment@0 { target-path = "/chosen"; '
    '__overlay__ { bootargs = ' + json.dumps(cmd) + '; }; }; };\n')
PY
dtc -@ -q -I dts -O dtb -o "$WORK/dtb/cmdline-overlay.dtbo" "$WORK/dtb/cmdline-overlay.dts"
fdtoverlay -i "$RAW" -o "$WORK/dtb/d1.dtb" "$WORK/dtb/cmdline-overlay.dtbo"

log "2/4 应用 ABL 身份覆盖层（msm-id / board-id / miboard-id）"
dtc -@ -q -I dts -O dtb -o "$WORK/dtb/identity.dtbo" "$ROOT/kit/liuqin-abl-boot-overlay.dts"
fdtoverlay -i "$WORK/dtb/d1.dtb" -o "$WORK/dtb/d2.dtb" "$WORK/dtb/identity.dtbo"

log "3/4 导出 stock 覆盖层符号（sink）"
python3 "$ROOT/kit/abl-symbols.py" \
  --boot-dtb "$WORK/dtb/d2.dtb" \
  --symbols-from-dtb "$WORK/boot/upstream.dtb" \
  --sink-phandle \
  --dtc "$(command -v dtc)" \
  --output "$OUT/liuqin-abl.dtb"

log "4/4 校验最终 DTB"
dtc -I dtb -O dts -o "$WORK/dtb/final.dts" "$OUT/liuqin-abl.dtb" 2>/dev/null
for want in 'qcom,msm-id' 'qcom,board-id' 'xiaomi,miboard-id' 'bootargs = ' 'simple-framebuffer'; do
  grep -q "$want" "$WORK/dtb/final.dts" || die "最终 DTB 缺少 $want"
done
grep -q "__symbols__" "$WORK/dtb/final.dts" || die "最终 DTB 没有 __symbols__"
log "DTB 完成: $OUT/liuqin-abl.dtb（$(stat -c %s "$OUT/liuqin-abl.dtb") 字节）"
