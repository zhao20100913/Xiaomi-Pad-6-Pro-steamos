# 交接（2026-12-10）

> 给下一个会话/下一个人的状态说明。仓库：`zhao20100913/Xiaomi-Pad-6-Pro-steamos`

## 一、已经能用的产物（Release）

| 标签 | 内容 | 状态 |
| --- | --- | --- |
| `v0.4.0-kit-bundle` | Arch Linux ARM + Steam + kit 7.3.6，kit 安装器三件套 | `inspect_package` 通过 |
| `v0.6.0-zaviya-kit` | Zaviya 的 SteamOS-ARM rootfs + kit 7.3.6，三件套 | `inspect_package` 通过 |
| `v0.5.0-aluminium-gsi` | Aluminium（Android 16 quartz）system 的 sparse 镜像 + fastbootd 脚本 | 有，但**平板已是 Linux 分区，需先恢复 Android** |

三件套 = `installer.img` + `boot.img` + `rootfs.tar.gz`（分卷）。装法见 `docs/kit-bundle.md`：
`uv run --project installer installer/install-gui.py --bundle <dir>`。
**真机一次都没验证过。**

## 二、流水线（.github/workflows）

| 文件 | 作用 |
| --- | --- |
| `build-kit.yml` / `steamos-kit.yml` | 内核（kit 7.3.6）→ Steam Frame 用户态（早期路线） |
| `kernel-direct.yml` | 不走 Devbox 的备选内核构建 |
| `arch-steam.yml` | Arch + gamescope + Valve arm64 Steam 客户端（非 kit 契约） |
| `bundle-build.yml` | Arch+Steam → kit 三件套（v0.4.0 来源） |
| `rec-build.yml` / `rec-ui-adbd.yml` / `rec-assemble.yml` | kit 的 RAM 安装环境 `installer.img` 构建链 |
| `zaviya-build.yml` | Zaviya rootfs + kit 内核 → 三件套（v0.6.0 来源） |
| `aluminium-gsi.yml` | Android GSI → sparse + 刷写脚本（v0.5.0 来源） |
| `chromaos-build.yml` | FydeOS/ChromaOS 移植（进行中） |
| `stock-inventory.yml` | 原厂 ROM 盘点（vendor_boot/uefi） |
| `publish.yml` / `inspect.yml` / `inspect-gsi.yml` / `inspect-zaviya.yml` | 发布与只读勘察 |

## 三、正在跑 / 最近状态

- `chromaos-build`：48573970945（进行中）；上一轮 48573123366 挂在固件池权限（已修）
- `stock-inventory`：48571551951（进行中，7 GB ROM 慢）

## 四、ChromaOS / FydeOS 移植进度

按 [手册](https://github.com/Project-ChromaOS/docs/blob/main/02-new-device-porting.md)：

- ✅ 设备骨架：`chromaos/device-xiaomi-liuqin/device.yaml`（soc sm8475、qcom-adreno、systemd-boot、kernel 7.3.6-liuqin…）
- ✅ 内核片段：`chromaos/kernel-chromaos.config`（VKMS、xt_bpf、NTFS3、BLK_DEV_RAM、NULL_TTY、PCIe hotplug；其余 binderfs/PSI/UFS/ext4-security 本来就满足）
- 🔄 第一版镜像：`chromaos-build.yml` 跑 `TASK=validate` → `TASK=image MODE=loopback SIZE_GB=20`
- ⏳ UEFI：`document97/uefi-liuqin`，需 liuqin 的 `vendor_boot` DTB（等 `stock-inventory`），`binaries=pong` 可构建 `Mu-liuqin.img`
- ⏳ 需要用户提供：FydeOS VMware ARM64 包（已给过链接：`download.fydeos.io/v23.1/FydeOS-VMWare-v23.1-Preview1-arm64-com.zip`）

## 五、已知坑（都踩过）

1. `lib -> usr/lib` + `usr/lib/firmware -> ../../lib/firmware` 符号链接环 → 先实体化再 rsync；
2. 上游固件池里 `nfa765/` 权限为 0 → `chmod -R a+rX`；
3. `tar | head` 在 `pipefail` 下 SIGPIPE → 先落文件；
4. `dd` 读够就退出会让 `zstd` 报 SIGPIPE → 只看 `dd` 的退出码；
5. kit 安装器产物实际叫 `native-installer/recovery.img`，要复制成 `installer.img`；
6. kit 的模块在 `modules.tar` 里（成员 `usr/lib/modules/<rel>/`，strip 3 层）；
7. Rec 内核构建要放行 `CONFIG_OPENSSL_SUPPORTS_ML_DSA` 的 Kconfig 漂移；
8. `build-native` 前要跑 `python3 build/lib/aosp_mkbootimg.py`；
9. vmdk→raw 需要 `qemu-img`（qemu-utils）。

## 六、悬而未决

- Wi-Fi：固件（WCN6855 `.zst`）底包本来就有；缺的是原厂 `bd_m81.elf`（在 ROM 的 super.img 里），真机若报 board 不匹配再从 ROM 取；
- 真机验证：所有镜像都未上机；
- 平板当前是 Linux 分区（Android 已不在），要用 GSI 需先刷原厂 ROM。
