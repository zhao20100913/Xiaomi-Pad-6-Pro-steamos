#!/usr/bin/env bash
# chromaos/make-boot-img.sh —— 给 ChromaOS 出一份 ABL 能启的 boot.img（B 路线）。
#
# 背景：ChromaOS 的 ESP 路线要 UEFI（Mu-Silicium）才能起 systemd-boot；平板的 ABL
# 不读 ESP。但 ChromaOS 的 /init 只是从 /proc/cmdline 里读 chroma.* 参数，所以只要
# 有人把「内核 + ChromaOS initrd」启动起来、cmdline 给对，它照样能循环挂载镜像。
# 这里复用 kit 的 ABL 手艺（msm-id/board-id + __symbols__ sink），换掉内核载荷。
#
# 环境变量：
#   WORK         工作目录（默认 /mnt/steamos-work）
#   OUT          产物目录（默认 $WORK/bootimg）
#   KERNEL_DIR   kernel-out 目录（要有 Image、liuqin.dtb）
#   INITRD       ChromaOS 的 initrd-chroma.img（默认取 $WORK/out/esp/chroma-liuqin/ 里的）
#   PARTLABEL    镜像所在分区的 GPT PARTNAME（默认 chroma）
#   IMGPATH      镜像在分区里的路径（默认 /chroma-liuqin/fydeos.img）
#   ROOTPART     镜像里的根分区序号（默认 3 = ROOT-A）
#
# 注意 PARTLABEL：ChromaOS 的 init 只按「精确 GPT 名」找宿分区，自动探测的名单是
# win_data / Data / userdata / chroma / linux。kit 安装器建出来的分区叫
# lqr_<12位hex>，所以安装完要把实际名字填进 PARTLABEL 重新出一次 boot.img。
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
OUT="${OUT:-$WORK/bootimg}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PARTLABEL="${PARTLABEL:-chroma}"
IMGPATH="${IMGPATH:-/chroma-liuqin/fydeos.img}"
ROOTPART="${ROOTPART:-3}"
INITRD="${INITRD:-$WORK/out/esp/chroma-liuqin/initrd-chroma.img}"

[[ -r "$INITRD" ]] || die "缺少 ChromaOS initrd: $INITRD（先跑 image 构建）"
[[ -r "$KERNEL_DIR/Image" ]] || die "缺少内核 Image: $KERNEL_DIR/Image"

mkdir -p "$OUT"

# ChromaOS 自己的选项（来自 ChromaOS/tools/chroma-build.py 的 base_opts + device.yaml）
CHROMA_OPTS="acpi=off audit=0 loop.max_part=15 console=tty0 loglevel=7 init=/init
rootwait ro noresume chromiumos.allow_overlayfs cros_efi cros_debug enforcing=0
cpuidle.governor=teo chroma.partlabel=$PARTLABEL chroma.img=$IMGPATH chroma.rootpart=$ROOTPART"

# 面板/显示这些是 kit 内核的模块参数，缺了两块屏大概率不亮。去掉 systemd 专用的那几个。
HW_OPTS="clk_ignore_unused initcall_blacklist=simplefb_driver_init qcom_q6v5_pas.slpi_auto_boot=0
deferred_probe_timeout=60 msm.liuqin_oem_video_order=1 msm.liuqin_oem_shutdown_order=1
msm.liuqin_cmd_dma_schedule=1
panel_novatek_nt36532.liuqin_skip_power_on_wait=1
panel_novatek_nt36532.liuqin_skip_post_reset_wait=1
panel_novatek_nt36532.liuqin_skip_post_pps_wait=1
panel_novatek_nt36532.liuqin_live_60=1 panel_novatek_nt36532.liuqin_live_60_csot=1
panel_novatek_nt36532.liuqin_live_all=1"

BOOTARGS_FILE="$OUT/chroma-bootargs.txt"
tr '\n' ' ' <<< "$HW_OPTS $CHROMA_OPTS" | tr -s ' ' ' ' | sed 's/ $/\n/' > "$BOOTARGS_FILE"
log "bootargs: $(cat "$BOOTARGS_FILE")"
log "（PARTLABEL=$PARTLABEL IMGPATH=$IMGPATH ROOTPART=$ROOTPART）"

# 1) ABL DTB：换内核、换 cmdline
BOOTARGS_FILE="$BOOTARGS_FILE" OUT="$OUT" KERNEL_DIR="$KERNEL_DIR" WORK="$WORK" \
  bash "$ROOT/kit/make-dtb.sh"

# 2) 打包 boot.img。initrd 已经是 cpio.gz，直接塞进 ramdisk 位。
[[ -s "$WORK/boot/upstream-boot.img" ]] || {
  curl -fL --retry 3 -o "$WORK/boot/upstream-boot.img" \
    "${BOOT_TEMPLATE_URL:-https://github.com/yzddmr6/xiaomipad-6pro-mainline/releases/download/v0.6.0/boot.img}"
}
python3 "$ROOT/kit/pack-boot.py" \
  --orig "$WORK/boot/upstream-boot.img" \
  --kernel "$KERNEL_DIR/Image" \
  --dtb "$OUT/liuqin-abl.dtb" \
  --ramdisk "$INITRD" \
  --cmdline-file "$BOOTARGS_FILE" \
  --output "$OUT/chroma-boot.img"

ls -lh "$OUT/chroma-boot.img"
sha256sum "$OUT/chroma-boot.img" "$OUT/liuqin-abl.dtb" | tee "$OUT/SHA256SUMS-abl.txt"
log "ABL boot.img 完成：$OUT/chroma-boot.img"
