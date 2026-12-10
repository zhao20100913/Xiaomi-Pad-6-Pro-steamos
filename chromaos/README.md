# ChromaOS（FydeOS）移植工作区

按 [Project ChromaOS 移植手册](https://github.com/Project-ChromaOS/docs/blob/main/02-new-device-porting.md) 为 liuqin 起的最小骨架。

## 已完成

- `device-xiaomi-liuqin/device.yaml`：`new-board` 脚手架产物（soc sm8475、qcom-adreno、kernel/Image、sm8475-xiaomi-liuqin.dtb）
- `kernel-chromaos.config`：给 kit 7.3.6 内核补的 ChromeOS/ARC++ 片段。kit 原配置已经满足
  `BINDERFS` / `BINDER_IPC` / `PSI` / `SCSI_UFS_QCOM` / `EXT4_FS_SECURITY` / `BLK_DEV_LOOP`，
  这里只补 `VKMS`、`xt_bpf`、`NTFS3`、`BLK_DEV_RAM`、`NULL_TTY`、`PCIE hotplug`。

## 还缺

1. **FydeOS VMware ARM64 镜像**（`chroma-build.py --vmware`）——出镜像的硬输入；
2. `Mu-liuqin.img`：`document97/uefi-liuqin` 用 `binaries=pong` + liuqin 的 `vendor_boot` DTB 构建
   （原厂 ROM 盘点在进行）；
3. `kernel/Image`、`kernel/sm8475-xiaomi-liuqin.dtb`、`kernel/modules.tar.zst` 从 kit kernel-out 填；
4. 固件集：`common/regulatory`、`wlan/qcom-wcn6855`（我们已有 WCN6855）、`board/xiaomi-liuqin`。
