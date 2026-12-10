# 交接（2026-12-10 深夜更新）

> 给下一个会话/下一个人的状态说明。仓库：`zhao20100913/Xiaomi-Pad-6-Pro-steamos`

## 一、产物（Release）

| 标签 | 内容 | 状态 |
| --- | --- | --- |
| `v0.7.0-chromaos-liuqin` | **FydeOS/ChromaOS 首版镜像**：`fydeos.img.gz`（1.53 GB，20 GiB 稀疏盘）+ `esp.tar.zst` + `SHA256SUMS.txt` | 构建通过，未上机 |
| `v0.6.0-zaviya-kit` | Zaviya SteamOS-ARM rootfs + kit 7.3.6，三件套 | 流水线因固件权限挂过，已修（本轮未重跑） |
| `v0.4.0-kit-bundle` | Arch Linux ARM + Steam + kit 7.3.6，三件套 | 同上 |
| `v0.5.0-aluminium-gsi` | Aluminium（Android 16）sparse + fastbootd 脚本 | 需先恢复 Android 分区 |
| `v0.2.0-kit` | 早期 kit 内核 + SteamOS 用户态 boot.img | — |

**所有镜像都还没在真机上启动过。**

## 二、ChromaoOS/FydeOS 这条路（本轮主攻）

构建链（`chromaos-build.yml`，跑一次约 8 分钟）：

```
kernel-out(47496537649)  +  FydeOS VMware v23.1 arm64 vmdk
   + device-xiaomi-liuqin + boards/xiaomi-liuqin.yaml
   → compile.sh TASK=validate → TASK=image MODE=loopback SIZE_GB=20
   → out/fydeos.img.gz（1.53 GB）+ out/esp/（Image 55 MB + initrd 258 KB + dtb 134 KB）
```

loopback 启动参数：`chroma.partlabel=win_data chroma.img=/chroma-liuqin/fydeos.img
chroma.rootpart=3` —— 即 **ESP 上的 systemd-boot 起内核，镜像文件放在 label 为
`win_data` 的分区里，由 ChromaOS 自己的 initramfs 循环挂载**。所以上机需要：
1. 一个带 systemd-boot 的 ESP，把 `esp.tar.zst` 解到根上；
2. `win_data` 分区，把 `fydeos.img.gz` 解开成 `/chroma-liuqin/fydeos.img`。

**这两个东西在平板上的实际位置还没确认**（平板现在是从 PMOS/kit 那套分区过来的）。

## 三、原厂 ROM 盘点（已完成）

`stock-inventory` 已成功（run 48576586340），ROM 是 `liuqin_images_OS2.0.6.0.VMYCNXM_15.0`，
拿到：`vendor_boot.img`(96 MB)、`uefi.elf`(2.7 MB)、`uefi_sec.mbn`、`dtbo.img`(24 MB)。
已从中抽出 `liuqin-cape.dtb`（6.44 MB，**里面是 14 个串联的 DTB**，ABL 按
msm-id/board-id 选一个）。

## 三·五、B 路线（ABL，绕开 UEFI）

UEFI 那条要自己 fork `document97/uefi-liuqin`（PAT 建 fork 403），所以先用平板自己的 ABL：

- `chromaos/make-boot-img.sh` → `chroma-boot.img`（kit 内核 Image + ChromaOS initrd +
  带 msm-id/board-id 的 ABL DTB，cmdline 里有 `chroma.partlabel/chroma.img/chroma.rootpart`）；
- 已发布进 v0.7.0：`chroma-boot.img`(20,078,592 B)、`liuqin-abl.dtb`、`chroma-bootargs.txt`、
  `initrd-chroma.img`；
- **kit 安装器装不了这份镜像**：`installer/liuqin_gui/multiboot.py:37` 校验 rootfs 里的
  native-root 引导绑定契约，`engine.py:34` 材料写死三件套。只能当分区工具用；
- 完整步骤见 `docs/chromaos-abl-install.md`（分区分区 → 记 PARTNAME → 按名字重出 boot.img
  → Rec 里铺镜像 → 刷 `linux_boot`）。

**坑**：`PARTLABEL` 必须是构建期输入，因为 ChromaOS 的 init 只按精确 GPT 名找宿分区
（自动探测名单只有 win_data/Data/userdata/chroma/linux），而安装器建的分区叫
`lqr_<12位hex>` —— 所以流程里必然有一次「看到名字后重跑」。

## 三·六、A 路线（UEFI，`uefi-liuqin.yml`）

上游 `document97/uefi-liuqin` 只能在自己有写权限的仓库里派 workflow，当前 token 建 fork
被 403，所以改成**在本仓库直接编**：clone 上游 liuqin 分支（含 5 GB 子模块）→ 用 kit 的
`fetch-stock-rom.py` 现下原厂 ROM → 从 `vendor_boot.img` 抽 `liuqin-cape.dtb`
（`scripts/extract-vendor-boot-dtb.py`，6.2 MB，内含 14 个 DTB）→ 用 `images/uefi.elf`
当 liuqin 厂商模块（`scripts/import-liuqin-binaries.py`）→ `build_uefi.py -d liuqin`。

- run 48661066085 成功：`Mu-liuqin.img`（sha256 `9e9bcb5d…`）、`SILICIUM_UEFI.fd`；
- 产物是加密 7z（密码 = 派工作流时的 `artifact_password`，默认 `liuqin-uefi-local`），
  retention 14 天，**没有进 Release**（里面有 Xiaomi/Qualcomm 二进制）；
- 上机步骤见 `docs/chromaos-uefi-install.md`：`fastboot boot Mu-liuqin.img`（只进内存，
  不写分区）→ UniXNU 菜单 → ESP 上的 systemd-boot → ChromaOS。

## 四、悬而未决

| 项 | 说明 |
| --- | --- |
| 真机启动 | 一个都没验过。ChromaOS 镜像首次上机要先把分区布局摸清 |
| UEFI（Mu-Silicium） | `document97/uefi-liuqin` 的 workflow 需要 **自己的 fork** 才能派；当前 PAT 没有建 fork 权限（403），也没法设 secret。要么换个有 administration/actions 权限的 token，要么本地编 EDK2 |
| Wi-Fi | WCN6855 固件已打进镜像；原厂 `bd_m81.elf`（ROM 的 super.img 里）还没取，真机报 board 不匹配再说 |
| zaviya/bundle | 固件 0000 权限已修，但没重跑验证 |

## 五、已知坑（都踩过）

1. `lib -> usr/lib` + `usr/lib/firmware -> ../../lib/firmware` 符号链接环 → 先实体化再 rsync；
2. 上游固件池里 `nfa765/` 等条目权限 **0000**，`cp -a` 会把 0000 搬下去 → 已在
   `scripts/fetch-runtime.sh` 里统一 `chmod -R a+rX`，`make-initramfs.sh` 再兜一层。
   注意：光 chmod 不够，`du`/`tar` 仍会报 EACCES，所以 `pack-firmware.sh` 用
   `find -readable` + `tar --ignore-failed-read` 兜底；
3. `tar | grep | head` 在 `pipefail` 下 SIGPIPE → 先落文件（stock-inventory 就栽在这）；
4. `dd` 读够就退出会让 `zstd` 报 SIGPIPE → 只看 `dd` 的退出码；
5. kit 安装器产物实际叫 `native-installer/recovery.img`，要复制成 `installer.img`；
6. kit 的模块在 `modules.tar` 里（成员 `usr/lib/modules/<rel>/`，strip 3 层）；
7. Rec 内核构建要放行 `CONFIG_OPENSSL_SUPPORTS_ML_DSA` 的 Kconfig 漂移；
8. `build-native` 前要跑 `python3 build/lib/aosp_mkbootimg.py`；
9. vmdk→raw 需要 `qemu-img`（qemu-utils）；
10. **上游 `Project-ChromaOS/build` 只有 xiaomi-piano 的板级配方**，liuqin 的必须由
    CI 自己铺进 `$CHROMA/build/boards/`，否则 validate 直接 `Unknown board`；
11. **FydeOS 的 ROOT-A 只有 2.59 GiB、实测剩 560 MiB**，整池固件 912 MiB 塞不进去
    → 必须按白名单打包（现在是 GPU/DSP/WLAN/BT/触控/法规库，26 MB）；
12. `gh release create` 不接受目录（`out/esp` 是目录），且 1.5 GB 资产偶发 504
    → 只传文件 + 单个资产重试。

## 六、有用的命令

```bash
# 触发（需要 /root/.sp-token 这个有 actions:write 的 token）
curl -X POST -H "Authorization: Bearer $T" \
  https://api.github.com/repos/zhao20100913/Xiaomi-Pad-6-Pro-steamos/actions/workflows/chromaos-build.yml/dispatches \
  -d '{"ref":"main","inputs":{"kernel_run":"47496537649","mode":"loopback","size_gb":"20","release_tag":"v0.7.1-chromaos-liuqin"}}'

# 本地复验设备包（需要 kernel-out 的四个资产，占位也行）
cd chroma && python3 build/lib/chroma_meta.py --board xiaomi-liuqin --task validate --workspace .
```
