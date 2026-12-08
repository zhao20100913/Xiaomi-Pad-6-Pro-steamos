# Aluminium GSI 安装（liuqin）

镜像：`Aluminium-quartz-CL2B.260330.037_MysticGSI.img`
格式：**raw ext4**（Android system 分区内容，不是 sparse、不是 super），4.72 GiB。

## 前提

- 平板已解锁，Android 能进 fastboot / fastbootd。
- 电脑有 platform-tools（adb + fastboot）。
- 备好原厂 `vbmeta.img`：GSI 要关 verity/verification，否则可能起不来。
  从原厂 fastboot ROM 的 `images/vbmeta.img` 取。

## 步骤

```bash
# 0) userdata 会被 -w 清掉，先备份
fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img

# 1) 进 fastbootd（不是 bootloader）
fastboot reboot fastboot
fastboot getvar is-userspace     # 应为 yes

# 2) 写 system
fastboot delete-logical-partition system_a || true
fastboot flash system system.sparse.img
fastboot -w
fastboot reboot
```

`flash.sh` 就是 1–2 步；它会先把 `system.sparse.img.part-*` 合并成 `system.sparse.img` 再刷。

## 回退

- 刷回原厂完整 fastboot ROM（`super.img` 等），或
- `fastboot flash system <原厂 system.img>`（如果你解出来过）。

## 已知风险

- 这是 Android 16（quartz）GSI，平板原厂是 MIUI 的 vendor；**GSI 与 vendor 的 API 级别
  不匹配时可能卡开机**（黑屏/无限重启）。
- 首次开机 5–15 分钟，不要中途断电。
- 原厂 system 若比 GSI 小，`fastboot flash system` 会自动 resize；失败就先
  `delete-logical-partition system_a` 再刷。
- 只换 system，不动 boot/vendor/dtbo；安全补丁级别差异仍可能让 keymaster/gatekeeper 失败。
