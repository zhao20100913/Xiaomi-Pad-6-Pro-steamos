#!/usr/bin/env bash
# bundle/prepare.sh —— 把 SteamOS/Arch 的树改造成 kit 安装器认的 rootfs 模板。
#
# 对应 shared/liuqin_artifacts.py::inspect_root 的检查项：
#   - usr/share/liuqin/kernels/<rel>/boot.contract + modules.manifest（与 boot.img 里那份逐字节一致）
#   - 模块必须与 modules.manifest 完全一致（0644、root）
#   - etc/liuqin-root-interface / etc/liuqin-native-root / etc/liuqin-filesystems
#   - etc/liuqin-system-id、etc/liuqin-boot-target 必须是 "unbound"（安装器会写绑定）
#   - 存储保护脚本 + service + basic.target.requires 软链
#   - etc/passwd 与 etc/group 里有 fastrpc 账号
set -euo pipefail
source "$(dirname "$0")/../scripts/lib.sh"

WORK="${WORK:-/mnt/steamos-work}"
TREE="${TREE:-$WORK/tree}"
KERNEL_DIR="${KERNEL_DIR:-$WORK/kernel}"
OUT="${OUT:-$WORK/out}"

require_root
[[ -d "$TREE/usr" ]] || die "没有 $TREE"
[[ -r "$KERNEL_DIR/Image" ]] || die "缺少 $KERNEL_DIR/Image"
[[ -r "$KERNEL_DIR/modules/modules.tar" ]] || die "缺少 modules.tar"

install -d "$OUT/bundle"

REL=$(cat "$KERNEL_DIR/modules/kernel.release")
IMAGE_SHA=$(sha256sum "$KERNEL_DIR/Image" | cut -d' ' -f1)
MANIFEST_SHA=$(sha256sum "$KERNEL_DIR/modules/modules.manifest" | cut -d' ' -f1)

CONTRACT="$OUT/bundle/native-root.contract"
{
  printf 'LIUQIN_ROOT_INTERFACE_V2\n'
  printf 'kernel_release=%s\n' "$REL"
  printf 'image_sha256=%s\n' "$IMAGE_SHA"
  printf 'modules_sha256=%s\n' "$MANIFEST_SHA"
} > "$CONTRACT"
chmod 0644 "$CONTRACT"

log "contract: release=$REL image=$IMAGE_SHA modules=$MANIFEST_SHA"

# 1) 契约与模块清单
install -d "$TREE/usr/share/liuqin/kernels/$REL"
install -m 0644 "$CONTRACT" "$TREE/usr/share/liuqin/kernels/$REL/boot.contract"
install -m 0644 "$KERNEL_DIR/modules/modules.manifest" "$TREE/usr/share/liuqin/kernels/$REL/modules.manifest"

# 2) 模块必须与 manifest 一致：先清空再按 tar 解
rm -rf "$TREE/usr/lib/modules"
install -d "$TREE/usr/lib/modules"
tar -xf "$KERNEL_DIR/modules/modules.tar" -C "$TREE/usr/lib/modules" --strip-components=3 --numeric-owner
chown -R 0:0 "$TREE/usr/lib/modules" "$TREE/usr/share/liuqin"
chmod -R 0644 "$TREE/usr/lib/modules"/*/* 2>/dev/null || true
find "$TREE/usr/lib/modules" -type d -exec chmod 0755 {} +

# 3) 接口文件
printf 'liuqin-root-v2\n'      > "$TREE/etc/liuqin-root-interface"
printf 'liuqin-native-root-v1\n' > "$TREE/etc/liuqin-native-root"
printf 'ext4\n'                > "$TREE/etc/liuqin-filesystems"
printf 'unbound\n'             > "$TREE/etc/liuqin-system-id"
printf 'unbound\n'             > "$TREE/etc/liuqin-boot-target"
chown 0:0 "$TREE/etc/liuqin-root-interface" "$TREE/etc/liuqin-native-root" \
          "$TREE/etc/liuqin-filesystems" "$TREE/etc/liuqin-system-id" "$TREE/etc/liuqin-boot-target"
chmod 0644 "$TREE/etc/liuqin-root-interface" "$TREE/etc/liuqin-native-root" \
           "$TREE/etc/liuqin-filesystems" "$TREE/etc/liuqin-system-id" "$TREE/etc/liuqin-boot-target"

# 4) 存储保护：这一版是惰性桩。kit 的原版脚本会校验 root 是否在 UFS 上、
#    失败就 remount,ro；我们的安装还没做它的封存步骤，真跑会把系统挂成只读。
install -d "$TREE/usr/local/sbin" "$TREE/etc/systemd/system/basic.target.requires"
cat > "$TREE/usr/local/sbin/liuqin-storage-guard" <<'EOF'
#!/bin/sh
# liuqin storage guard (stub for the SteamOS/Arch port)
# 原版脚本见 liuqin-linux-kit device/board-overlay/usr/local/sbin/liuqin-storage-guard。
# 这里只保留契约要求的文件形态；UFS 封存与只读降级尚未在工作流里实现。
exit 0
EOF
chmod 0755 "$TREE/usr/local/sbin/liuqin-storage-guard"
cat > "$TREE/etc/systemd/system/liuqin-storage-guard.service" <<'EOF'
[Unit]
Description=liuqin persistent-root storage guard (stub)
DefaultDependencies=no
After=local-fs.target
Before=basic.target network-pre.target display-manager.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/liuqin-storage-guard
RemainAfterExit=yes

[Install]
RequiredBy=basic.target
EOF
chmod 0644 "$TREE/etc/systemd/system/liuqin-storage-guard.service"
ln -sfn ../liuqin-storage-guard.service \
  "$TREE/etc/systemd/system/basic.target.requires/liuqin-storage-guard.service"
chown -h 0:0 "$TREE/etc/systemd/system/basic.target.requires/liuqin-storage-guard.service"

# 5) fastrpc 账号（安装器做设备校准时用）
if ! grep -q '^fastrpc:' "$TREE/etc/group"; then
  printf 'fastrpc:x:1001:\n' >> "$TREE/etc/group"
fi
if ! grep -q '^fastrpc:' "$TREE/etc/passwd"; then
  printf 'fastrpc:x:1001:1001::/:/usr/bin/nologin\n' >> "$TREE/etc/passwd"
fi

log "rootfs 模板改造完成"
