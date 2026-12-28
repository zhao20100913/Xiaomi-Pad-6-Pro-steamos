# Zaviya 移植踩坑手册（给 AI 执行者）

> 来源：Xiaomi Pad 6 Pro（liuqin / SM8475）上把 **Zaviya 1.5（SteamOS ARM）** 跑起来的过程（2026-12）。
> 用途：把这些经验复用到**其他设备**上移植 Zaviya。
> 约定：✅ = liuqin 真机验证过；⚠️ = 踩过，但换设备需重新确认前提；📌 = 接口/契约要求；❓ = 未验证线索。
> 读法：先读 §0、§1、§10，再按 §2–§9 做；§11 是坑速查表。

---

## 0. 一句话原则

**不要从零编译发行版/内核。** Zaviya 移植 = 「拿目标设备**已经能启动的 Linux 底座**（内核 Image + 模块 + DTB + 固件 + 已知可启动的 boot.img 头模板），换上 Zaviya 的 rootfs（SteamOS ARM 用户态），按 kit 安装器的契约打成一个 boot.img + rootfs + installer.img 三件套」。

- 顺序不能反：**先有能开机进 TTY 的目标设备 Linux 底座，再谈 Zaviya**。
- 一次只改一类东西，验证一件事；保留每次的 SHA 与日志。
- 迭代尽量走 **只出 boot.img 的快速通道**（约 10 分钟），不要动不动全量出三件套。
- 本手册的文件路径均相对本仓库（`zhao20100913/Xiaomi-Pad-6-Pro-steamos`，下称"仓库"）。

---

## 1. 产物与路线（先搞清楚要交什么）

### 1.1 Zaviya 镜像是什么

Zaviya 1.5 发布的是**整卡镜像**（`https://downloads.zaviyaos.workers.dev/1.5/`，`zaviya-sm8550-1.5.0.img.zst`；sm8550 版）。实测布局：

| 分区 | 内容 | 大小 |
| --- | --- | --- |
| p1 | FAT（ABL 的 Android boot 镜像） | 512 MiB |
| **p2** | **ext4，SteamOS ARM root** | **14.1 GiB** |
| p3 | ext4，home | 3.4 GiB |

- **只用 p2**；内核、DTB、固件、引导、home 都用自己的。
- 镜像里**没有**目标设备的内核/DTB/固件——必须你配。
- 流式切 p2（别落 18 GB 整卡）：

```bash
zstd -dc zaviya-sm8550-1.5.0.img.zst \
  | dd of=zaviya-rootfs.ext4 bs=512 skip=1050624 count=29472768 conv=sparse
```

  - `skip=1050624`（p2 起始扇区）、`count=29472768`（扇区数）。⚠️ 这两个数**只对 1.5.0 这份镜像**。**第一次搞错过：扇区数少算 1000 万**，rootfs 被截短，`blkid`/解包全错。换镜像/换版本前先 `fdisk -l`/`sfdisk -d` 自己核对。
  - `set -o pipefail` 下 `dd` 读够就退出，`zstd` 会收到 SIGPIPE。**只看 dd 的退出码**：

```bash
set +e +o pipefail
zstd -dc img | dd of=out bs=512 skip=… count=… conv=sparse
RC=${PIPESTATUS[1]}
set -e -o pipefail
[[ $RC -eq 0 ]] || exit 1
```

  - 同样的 SIGPIPE 陷阱：**`cmd | head` 在 pipefail 下会把脚本杀掉**（`tar | head`、`grep | head` 都踩过）。先落文件再 head，或 `|| true`。
  - 下载要断点续传（`curl -fL -C - --retry 3` + 外层循环重试），源站会断流。

### 1.2 三条流水线（按速度选）

| workflow | 作用 | 何时用 |
| --- | --- | --- |
| `zaviya-build.yml` | 全量：Zaviya rootfs → 三件套 + `inspect_package` 自检 + Release | 改完树/固件/契约后 |
| **`zaviya-bootimg.yml`** | **只出 boot.img**（约 10 分钟，不碰 rootfs、不打包） | 调 initramfs / DTB / bootargs / switch_root 时，**首选** |
| `kernel-direct.yml` / `kernel-publish.yml` | 备选内核构建（不走 Devbox）；把 kernel-out 发 Release | 必须改内核时 |

- 只需换 boot 时（Zaviya rootfs 已经写好）：给 `zaviya-bootimg.yml` 传 `kernel_release`（从 Release 取 kernel-out），别用会过期的 `kernel_run`。
- `zaviya-build.yml` 输入：`kernel_release`（推荐）、`installer_run` 或 `installer_release`（工件过期就从 Release 取 installer.img）、`release_tag`、`debug_boot`（默认 1 = 停在 multi-user，便于调试）。

### 1.3 三件套（kit 安装器契约）📌

- kit 安装器要的文件：`boot.img` + `rootfs.tar.gz`（分卷或整包）+ `installer.img` + `SHA256SUMS`。
- `installer.img` = kit 的 Recovery（构建产物实际叫 **`native-installer/recovery.img`**，要复制改名为 `installer.img`；从 Release 回退拿到的 `installer.img` 是平铺的，找文件要兼容两种路径）。
- 安装器会自己做：临时 `fastboot boot installer.img` → ADB 会话 → 扫真实 GPT → 分区 → 铺 rootfs → 绑定 boot_a。
- **装之前必须过自检** `inspect_package()`（见 §6）。
- 分卷：`zaviya-kit-rootfs.tar.gz.part-00/01/02`（每卷 ≤2 GB，Release 单资产上限），接收方

```bash
cat parts-* > rootfs.tar.gz && sha256sum -c SHA256SUMS
```

  校验清单里是**相对文件名**，必须在那个目录里跑。

---

## 2. 目标设备底座（内核 / 模块 / 固件 / DTB）

- **最快路径**：目标设备上已有社区 mainline 内核/发行版（或有设备专属 `*-linux-kit` 这样的套件）→ 直接拿它的 `boot.img`（头模板 + DTB 符号）、`Image`、`liuqin.dtb`、`/lib/modules/<kver>`、`/lib/firmware`。
- liuqin 用的底座：上游 `yzddmr6/xiaomipad-6pro-mainline` v0.6.0 的 `boot.img`（头模板 + 符号来源）和 `rootfs.tar.gz.part-*`（只抠 `/lib/modules` 与 `/lib/firmware`）。
- **模块与内核必须同源**（vermagic 一致）。模块来自不同 Release 会加载失败。
- 模块产物有两种布局，要都认：
  - kit：`modules/{modules.tar, modules.manifest, kernel.release}`（`modules.tar` 成员是 `usr/lib/modules/<rel>/…`，解包要 **`--strip-components=3`**）；
  - kernel-direct：`modules/<kver>/` 目录树。
  - 用 `scripts/normalize-modules.sh` 归一（统一成 kit 布局）。
- ⚠️ 归一/打 manifest 时**排除 `build`、`source`**：它们可能是软链，也可能是**实体目录**（十几万头文件）→ `modules.tar` 涨到 GB、manifest 超契约上限（**4 MiB**）→ 装不上。现在脚本会删掉它们并打印模块树诊断。
- ⚠️ manifest 必须与装进 rootfs 的模块树**逐字节一致**：文件 0644 root、目录 0755；`prepare.sh` 是「先清空 `usr/lib/modules` 再按 `modules.tar` 解」来保证一致。
- kernel-direct 编内核要关 `CONFIG_LOCALVERSION_AUTO`（否则 `-dirty` 后缀，模块目录名/`uname -r` 对不上）。
- `kernel.release` 要在内核下载之后读；曾经因为读早了得到空 `KREL`。
- 固件坑见 §4。

---

## 3. rootfs 树改造（SteamOS → 可启动的普通 rootfs）

Zaviya rootfs 是 **SteamOS（Arch 系，用户态是 Steam Frame / VARIANT_ID=vr）**，不是普通桌面：

- 挂载取树：`mount -o loop,ro zaviya-rootfs.ext4 /mnt` → `rsync -aHAX --numeric-ids` 到工作树（保留硬链/xattr/属主）→ `chown -R $(id -u):$(id -g)` 交还 runner。
- ⚠️ **符号链接环**：SteamOS 树里 `lib -> usr/lib`，而 `usr/lib/firmware -> ../../lib/firmware`（绕回自己）。往 `usr/lib/firmware` rsync 会 `Too many levels of symbolic links`。
  → 先 `rm -f` 掉 `usr/lib/firmware`、`lib/firmware` 两个软链，建**实体目录**再 rsync 固件。
- ⚠️ **固件 0000 权限**：上游底包固件池里 `nfa765/` 等目录权限 `0000`，`cp -a` 原样搬进树 → 之后 `du`/`tar` 全 EACCES。在源头 `sudo chmod -R a+rX`（普通 chmod 进不去 0000 目录，要 sudo）；下游 `make-initramfs` 再兜一层；打包用 `--ignore-failed-read`/只收 readable 文件。
- **更新/Frame 专有服务全部 mask**（SteamOS 期望 btrfs 只读 A/B + Valve 服务器；我们这里是 ext4 单根可写）：
  - 系统级：`steamos-update`、`atomupd*`、`rauc`、`bootc-fetch-apply-updates`、`steamos-manager`、`steamos-boot`、`deckard-*`（音频/charging/fan/fpga/led/power/typec）、`dsp_service`、`steamvr-*`、`gpu-trace`、`iris-driver-rebind`、`setubootenv`、`adbd*`、`usb-gadget` 等。
  - 离线做法：`find /etc/systemd/system -type l -name <unit> -delete`，再 `ln -sfn /dev/null /etc/systemd/system/<unit>`（不依赖 dbus）。
  - ⚠️ **用户级也必须 mask** `steamos-manager.service` 与 `steamos-manager-session-cleanup.service`（`/etc/systemd/user/`）。它的 BusName 没有对应 root daemon，会永远 "starting"，把用户会话里所有依赖它的 job 全堵住 → **gamescope 永远起不来，journal 里连条目都没有**（真机确认）。
- ⚠️ **Steam 客户端没解包**：镜像里只有 `/usr/lib/steam/steam.tar.zst`，没有 `~/.local/share/Steam` → gamescope 能出帧但**黑屏无 UI**。加开机 oneshot 解到 `/home/steamos/.local/share/Steam`（`tar --zstd -xf`、`chown -R 1000:1000`、打 marker），`WantedBy=multi-user.target graphical.target` 并 enable。
- **默认会话改为 Game Mode**：`gamescope-wayland.desktop`。要同时改 3 处：`/etc/sddm.conf.d/steamos.conf`、`/var/lib/sddm/state.conf`、另加 `/etc/sddm.conf.d/zz-liuqin-session.conf`（`[Autologin] User=steamos Session=gamescope-wayland.desktop`）。Plasma 保留备用。
- 一般 Arch/chroot 坑（我们踩过）：
  - runner 里 chroot 前 bind `/dev /dev/pts /proc /sys /run`；`chroot` 里没有 `/etc/mtab` 时 libalpm 报 `CheckSpace` 误报；`chroot` 内把 `/` bind 到自身可绕过；直接 `pacman --disable-check-space`/补 mtab。
  - `/etc/resolv.conf` 可能是符号链接 → 改成实体文件再写。
  - `useradd/chpasswd` 在 chroot 里可能因 PAM 失败 → 直接向 `/etc/shadow` 写哈希。
  - Arch Linux ARM 默认有 uid 1000 的 `alarm` → 删掉再建 `steamos`（包/组 setup 时补 `video,render,input,audio,wheel`）。
  - Steam 用户的密码/SSH：调试期开 `ENABLE_SSH=1`，发布关。

---

## 4. 固件：必须同时进 initramfs 和 rootfs

- ⚠️ **原因**：kit/自编内核把 DRM(msm)、ath11k、BT、触控、remoteproc 都编成 `=y`（内建）→ 它们在 **initramfs 的 `/init` 阶段**就会 `request_firmware`。**只把固件放 rootfs 里，探测已经失败了**（真机表现：黑屏、无 WiFi、无触控）。所以同一批固件要**打进 initramfs**。
- liuqin 清单（换设备按自己的驱动核对路径/文件名）：
  - GPU：`qcom/sm8475/liuqin/a730_zap.mbn`、`a730_sqe.fw`/`.mdt`、`gmu_gen70000.bin`，以及顶层 `qcom/a730_*`；
  - DSP：`qcom/sm8475/liuqin/adsp.mbn` 等；
  - 触控：`novatek/liuqin/novatek_nt36532_m81_fw_csot.bin`；
  - WLAN/BT：`ath11k/WCN6855/hw2.0|hw2.1/*`、`qca/hpbtfw21.tlv`、`qca/hpnv21g.bin`；
  - 法规库：`regulatory.db`、`regulatory.db.p7s` 在 **固件根**（不在 `regulatory/` 目录里）。
- **WCN6855 在底包里没有**：从 linux-firmware 取 `amss.bin / board-2.bin / m3.bin / regdb.bin`（固定 sha256 校验）。
  - ⚠️ kernel.org 会连不上/超时（曾 134s 超时让整条构建挂掉）→ 用 `curl --retry 5 --retry-all-errors`，失败则回退 `apt-get download linux-firmware` 里抠同名文件（两条路都校验 sha）。
  - ⚠️ 上游更新过 `amss.bin`：硬编码 sha 会突然 fail（踩过）——更新 sha 或确保回退包可用。
  - `hw2.1` 常是 `hw2.0` 的软链、`updates/…` 目录复制要**只复制普通文件**并跳过同 inode（`-ef`）文件（否则 `cp: same file`）。
  - 原厂 `bd_m81.elf`（board.bin）没取到，先用 `board-2.bin`；若 ath11k 报 board 不匹配，去原厂 ROM 的 super.img 里取 `bd_m81.elf`。
- **音频 topology（AudioReach tplg）**：
  - kit 的 `build-liuqin-audio-topology.sh` + `linux-msm/audioreach-topology` 仓库的固定 commit `2af1f1ebb8d4fd03b5f53891467ddde2e208a8a0`。
  - ⚠️ **整库 clone 偶发 "unable to read tree"** → 改成按 SHA 精准取：`git init; git remote add …; git fetch --depth 1 origin <SHA>; git checkout FETCH_HEAD`。
  - ⚠️ 脚本的 `OUTPUT` 是**一个二进制文件**不是目录（第一次按目录 `cp -r` 失败）。
  - 产物路径：`usr/lib/firmware/updates/<KREL>/qcom/sm8450/Xiaomi-Pad-6-Pro-tplg.bin`（0644，`<KREL>` 来自 `$KERNEL_DIR/kernel.release`）。其他设备改成自己的 `qcom/<SoC>/<名字>.bin`。
- **背光**：kit Debian 配方靠 board-overlay 的 `liuqin-backlight-default.service` 点背光；Zaviya 流程没搬它 → **DRM 正常但面板全黑**（开机 logo 灰白后直接黑）。我们补了宽容版 `liuqin-backlight.service`（等 `/sys/class/backlight/*` 最多 30s，写默认/75% 亮度）。
  - 内核背光驱动要 `=y`（liuqin 是 `CONFIG_BACKLIGHT_KTZ8866=y`，kit 的 `native-display.config` 把 m 改 y）；`=m` 的话模块在 rootfs 里，initramfs/early 就点不亮。
- **WiFi**：ath11k 是 `=m`，但我们的流水线**从不跑 depmod** → udev 不会自动加载。免费办法：开机 `liuqin-wifi-bringup.service`：`depmod -a` → `modprobe ath11k` / `ath11k_pci` → 睡 10s → 把 PCI 设备、lsmod、`ip link`、dmesg 写 `/var/log/liuqin-wifi.log`。

---

## 5. boot.img：ABL 的三件东西 + 头部 + initramfs

### 5.1 为什么不能直接用内核编出来的 dtb

ABL（高通 bootloader）要的 DTB 有三个额外条件（缺一不可，`kit/make-dtb.sh` 全做了）：

1. **bootargs 写在 DT 的 `/chosen/bootargs`**，不是 boot 头部 cmdline（kit 内核读这里）。
   - 用 overlay 写 `/chosen`：`fragment@0 { target-path="/chosen"; __overlay__ { bootargs = "…"; }; }`。
2. **ABL 会把自己的 DTBO 往你的 DTB 上套**；mainline DTB 没有 `__symbols__` → 直接拒绝启动。
   - 把 stock 覆盖层会用到的所有 label 导出到一个惰性 sink 节点（liuqin 是 1781 个符号；脚本 `kit/abl-symbols.py`）。
   - **符号表不用下 7 GB 原厂 ROM**：直接取**已在该机启动过的上游 boot.img 中内置的 DTB**（我们取 v0.6.0 的），符号并集与 kit 期望一致。
3. **ABL 靠身份属性选 DTB**：`qcom,msm-id`、`qcom,board-id`、`xiaomi,miboard-id`（其他厂商用自己的 `vendor,miboard-id`，要确认）。缺一个都找不到。
- 最终校验（照做）：`dtc -I dtb -O dts` 后必须含 `qcom,msm-id`、`qcom,board-id`、`xiaomi,miboard-id`、`bootargs = `、`simple-framebuffer`、`__symbols__`。
- DTB 源：`$KERNEL_DIR/liuqin.dtb`（内核编出的）；身份 overlay：`kit/liuqin-abl-boot-overlay.dts`。

### 5.2 boot 头 + cmdline

- **复用已验证的 boot.img 头做模板**（ABL 对 v2 头的地址字段/page size/os_version 有既定用法）；只换 kernel/ramdisk/dtb 三段，保留 second/dtbo 段。打包器 `kit/pack-boot.py`。
- 头部偏移（Android boot v2）：`kernel_size@8`、`ramdisk_size@16`、`second_size@24`、`dtbo_size@1632`、`dtb_size@1648`；**id@576 是 SHA1 摘要**——我们 `pack-boot.py` 把它清零，liuqin 的 ABL 能启动（不校验）。❓换设备若 ABL 校验摘要：改完任一段后需重算 `sha1(kernel+ramdisk+dtb)` 或确认它不校验。
- cmdline 上限 512+1024-1 字节；头部 cmdline 可留空（liuqin 走 DT 的 `/chosen/bootargs`）。
- kernel 段要 gzip；各段按 `page` 对齐。

### 5.3 initramfs / init（最容易黑屏的一步）

- 静态 busybox：从 `ports.ubuntu.com` 的 `busybox-static_1.36.1-6ubuntu3.1_arm64.deb`（固定 sha）里取。init 用 `#!/bin/busybox sh`，所有命令走 `$BB`。
- initramfs 内容：
  - `/init`（`bundle/init`）、busybox 链接；
  - 早探测固件（§4）；
  - `/etc/liuqin-storage-mode` = `persistent`、`/etc/liuqin-root-profile` = `native-updatable`、`/etc/liuqin-multiboot` = `1`、`/etc/liuqin-filesystems` = `ext4`、`/etc/liuqin-native-root.contract`（可选）、`/usr/lib/liuqin/boot-target-v1.sh`（kit 的）。
- 找根（`bundle/init`）：
  1. 读安装器注入的 `/etc/liuqin-boot-target` → `root_partuuid` / `root_fstype`；
  2. 否则扫 `/sys/class/block/*/uevent` 找 `PARTNAME=linux_root`；
  3. 否则按 `LABEL="LIUQIN_ROOT"` 找。
  换设备要把这三套名字改成你的（或者装完后统一用安装器绑定）。
- ⚠️ **切根是最大的坑**。真机日志只留下 `LIUQINDBG … SWITCH_RETURNED`（无 console）→ **永久黑屏、USB 不枚举**。
  - 原因 1：busybox `switch_root` 要求新根是干净的 mountpoint、旧根不能残留挂载；我们没把 `/dev` 搬进新根。
  - 修法（切根前搬挂载点）：

    ```sh
    $BB mkdir -p /newroot/dev /newroot/proc /newroot/sys
    $BB mount --move /dev /newroot/dev 2>/dev/null || { $BB umount /dev/pts; $BB umount /dev; }
    $BB mount --move /proc /newroot/proc 2>/dev/null || true
    $BB mount --move /sys  /newroot/sys  2>/dev/null || true
    ```

  - 原因 2：liuqin 上 **busybox switch_root 即使 exec 成 PID 1 也返回失败**；子进程 chroot 会打印 Usage / 被 systemd 拒绝（systemd 要求 PID1 直接 exec 进来）。
    ✅ 最终可用：**`exec $BB chroot /newroot /sbin/init`**（实测能起 systemd）。
  - 切根前把现场写到 `/newroot/var/log/liuqin-initramfs.log`：`cmdline`、`/sys/class/backlight/*` 亮度、drm 状态、`/sys/class/graphics`、`dmesg | tail -4000`。黑屏时靠它回看。
- ⚠️ **让内核日志上屏**（调试期必备）：从 cmdline 去掉 `quiet`、`initcall_blacklist=simplefb_driver_init`、`drm_client_lib.active=`，加 `loglevel=7 systemd.show_status=true`，保留 `console=tty0`。`kit/native-bootargs.txt` 是 kit 的原始参数（含各 panel quirks），`zaviya-build.yml`/`zaviya-bootimg.yml` 里用 `sed` 去掉上面 3 项生成 `visible-bootargs.txt`。
- 启动目标：`debug_boot=1` 默认 `multi-user.target`（TTY/SSH），确认基本功能后再 `systemctl set-default graphical.target`。
- 串口/Console 判读：
  - 只在屏上看到内核日志后停住：initramfs/找根/切根问题；
  - 一直停在 fastboot/小米 logo（没有任何内核日志）：DTB/ABL 身份/内核没起来；
  - 内核日志能滚到 systemd 然后黑屏：背光/显示没起（看 `liuqin-backlight`）或用户态卡住；
  - 完全黑屏且无 ADB、无 fastboot：多半是 initramfs 切根失败（`SWITCH_RETURNED`）。

---

## 6. 安装器契约检查表（kit 安装器）

安装器是"按文件内容 + 权限"验收的，**差一项就失败**。`inspect_package()` 自检要过（`PYTHONPATH=$KIT_DIR/shared:$KIT_DIR/build/lib python3 …`）。

| 路径 | 要求 |
| --- | --- |
| `/usr/lib/modules/<rel>/…` | 与 `modules.manifest` **逐字节一致**；文件 0644、目录 0755、root 属主 |
| `/usr/share/liuqin/kernels/<rel>/boot.contract` | `LIUQIN_ROOT_INTERFACE_V2` + `kernel_release`/`image_sha256`/`modules_sha256`，**与 boot.img 内那份一致** |
| `/usr/share/liuqin/kernels/<rel>/modules.manifest` | 与 boot 内一致；≤ 4 MiB |
| `/etc/liuqin-root-interface` | `liuqin-root-v2` |
| `/etc/liuqin-native-root` | `liuqin-native-root-v1` |
| `/etc/liuqin-filesystems` | `ext4` |
| `/etc/liuqin-system-id` | `unbound`（安装器会写绑定） |
| `/etc/liuqin-boot-target` | `unbound` |
| 以上 `/etc/liuqin-*` | root:root 0644（overlay 里 0600 会被判"根文件系统支持信息无效"） |
| `liuqin-storage-guard`（脚本 + service + `basic.target.requires/` 软链） | 存档保护；我们的流程没做 UFS 封存 → **必须换桩**（`exit 0`），否则真机 root 会被挂只读 |
| `etc/liuqin-storage-policy` | **不要带**：boot 没声明版本（0），带 V2 会判"存储保护版本不匹配" |
| `/etc/passwd` `/etc/group` | 有 `fastrpc`（1001）账号 |
| `usr/local/{bin,sbin,libexec}` | 0755；`etc/systemd|udev|NetworkManager` 0644（kit 原仓是 0700/0600，要归一） |
| `/etc/liuqin` 目录 | 文档 0644 root；`usr/local`、`usr/share/liuqin` root 属主 |

- rsync 过来时用 `--numeric-ids`（`--numeric-owner` 是 tar 的参数，曾写错）。
- 板级 overlay（`kit/device/board-overlay/`，55 个文件）要铺进来并 enable 其中的服务（`liuqin-charge-thermal`、`liuqin-mipps-battery-auth(.path)`、`liuqin-display-policy`、`liuqin-rtc-restore/save`、`liuqin-wlan-mac`、`liuqin-bt-preconfigure`…）。⚠️ 之前只零散搬了 storage-guard，导致**真机充电不可用**。
- 板级 overlay 文件权限要归一（见上表）；`usable` 的 services 用 chroot 里 `systemctl enable`（失败不致命）。

---

## 7. 首次启动 / 调试 / 刷机

### 7.1 首次启动检查（按顺序）

```bash
uname -a
cat /proc/cmdline
ls /lib/modules/; ls /lib/firmware/qcom/sm8475/liuqin/ | head
dmesg | grep -iE 'adreno|panel|novatek|wcn6855|wcd938x' | head -30
ip a; ping -c1 1.1.1.1
systemctl --failed
ls /dev/dri; cat /sys/class/drm/card0-*/status 2>/dev/null
```

- 先 `multi-user.target`（`debug_boot=1`）确认 TTY/SSH/网络/DRM/Vulkan，再切图形（`systemctl set-default graphical.target`）。
- 首次进桌面黑屏不要反复刷：看 `dmesg`/`journalctl -b`/`/var/log/liuqin-*.log`。

### 7.2 黑屏时的两条救生通道

- **USB 网络**：configfs 建 RNDIS+ECM gadget → `usb0`=10.0.0.2/24（RNDIS）、`usb1`=10.1.0.2/24（ECM）；PC 端同网段设 .1 即可 ssh 进平板。⚠️ NetworkManager 里要 `unmanaged-devices=interface-name:usb0;interface-name:usb1`，否则 NM 会 DHCP 掉静态地址。
- **USB-C 方向**：Linux gadget 的 ADB/RNDIS **只有一个方向**能枚举（liuqin 踩过）；黑屏时重新插拔一次 Type-C 头通常就能连上 ADB。

### 7.3 刷机工具/流程坑

- ⚠️ **fastboot 用 30.0.5**：platform-tools 37.0.3 刷大镜像会按分区大小分配内存 → `std::bad_alloc`。
- ⚠️ **不要用 fastboot 直接写 12 GiB rootfs**：会写坏 ext4（`JBD2: no valid journal superblock`、目录 `Bad message`）。稳妥做法：进 Recovery / 现有 Linux，**在平板内** `mkfs.ext4 -L LIUQIN_ROOT /dev/sdaXX`，再用 GNU tar 解 rootfs（10.7 GiB），并核对 `/sbin/init`、`/usr/lib/systemd/systemd`。
- ⚠️ **UFS 可能被 Recovery 封只读**：`mkfs`/`dd` 报 `Operation not permitted` → 用 `blkro.py`（`ioctl(BLKROSET)`）解锁，或走 kit 的授权流程。
- ⚠️ **ABL 不认 misc 分区里的 `boot-fastboot` BCB**：写 misc 没用；回 fastboot 只能手动按 音量下+电源。
- 只刷 `boot_a`（`--set-active=a`）；不动 `boot_b`、Android。回滚 = 刷回原 boot.img。
- 扁平路径/分卷老坑：`parts.sha256` 里是相对文件名（在 bundle 目录里校验）；`installer.img` 可能来自 Release 回退（平铺）。
- kit 安装器全流程（真机前必读）：`uv run --project installer installer/install-gui.py --bundle <dir>`；`hardware` 不支持就退回"手工 tar + 只换 boot.img"路线（`zaviya-bootimg.yml`）。
- 黑屏强制关机：长按电源 10 秒。

### 7.4 调试证据

- 我们的可靠性来自"黑屏也要能取证"：
  - initramfs 里把现场写 `/newroot/var/log/liuqin-initramfs.log`；
  - rootfs 里装 `liuqin-bootlog.service`（dmesg/backlight/`systemctl --failed`/running units → `/var/log/`）；
  - 用日志分区的标记（如 liuqin 的 `/dev/sda15` 4 MiB 起始 64 KiB 处）写 `LIUQINDBG …` 阶段标记；黑屏时从 PC 读回；
  - 每轮改完先确认它**真的启动了**（同一条日志能复现你预期的阶段）。
- 串口/Console 判读见 §5.3。

---

## 8. 板级功能（触控 / Wi-Fi / 充电 / 音频）

- **触控（旋转矩阵——最容易白忙）**：
  - Game Mode（gamescope）用旋转 shader 转画面、KMS 不转平面，触摸会多转 90° → 需要 `LIBINPUT_CALIBRATION_MATRIX="0 1 0 -1 0 1"`（逆时针 90°，`(x,y)→(y,1-x)`）。
  - Plasma 走 KMS 旋转，内核会把触控一起转 → **不需要**矩阵；写死全局规则会让 Plasma 多转 90°。
  - 做法：开机按 SDDM 当前会话，在 `/etc/udev/rules.d/99-….rules` 写/删规则（`ATTRS{name}=="NVTCapacitiveTouchScreen"`，换设备改名字）；**必须在 sddm 之前**完成。不要在会话启动后 `udevadm trigger --subsystem-match=input`：真机验证会打断面板/触摸初始化 → 直接黑屏。
- **Wi-Fi（ath11k）**：`=m` 模块 + 从不 depmod → 无 wlan0。开机 `depmod -a` + `modprobe ath11k` / `ath11k_pci`（见 §4），把 `ip link`/dmesg 落盘。
- **充电/电池认证**：靠 kit 的 `board-overlay`（charging thermal、mipps battery auth、RTC、MAC、display policy、storage guard）。**不铺 board-overlay = 充电不可用**（踩过）。铺完注意权限、policy 版本、enable。
- **音频**：必须有 AudioReach topology（§4）+ UCM；liuqin 的拓扑名 `qcom/sm8450/Xiaomi-Pad-6-Pro-tplg.bin`。Zaviya 的 UCM 是给 PipeWire 写的；若换成 ChromeOS（CRAS）还要另调 UCM（那是另一个项目，不属本手册范围）。
- **其他**：`hwmon`/温度、风扇（liuqin 无 EC → 无风扇）、FastRPC、PAS remoteproc 固件（在 initramfs 里）；`qcom_q6v5_pas.slpi_auto_boot=0` 是 liuqin 的 bootarg（关闭 SLPI 自启）。

---

## 9. CI / 工程坑（GitHub Actions）

- runner 必须 `ubuntu-24.04-arm`；**本机没有 arm64 构建环境**，所有产物只能 CI 出：改仓库 → 推 main → dispatch → 等 → 发布 Release。
- ⚠️ **Actions artifact 只有 7 天** → 内核产物必须发 Release；下游用 `kernel_release` + `gh release download -p 'kernel-out.tar.zst*'` + sha256 校验。踩过：下游依赖 `kernel_run`，artifact 过期后"莫名其妙挂"。
- `gh` 在 `cd` 离开仓库后必须加 `-R owner/repo`（否则找不到仓库）。
- Release 1.5 GB 偶发 **504** → `gh release upload --clobber` 重试；`gh release create` 不接受目录（先打包再上传）；只重试单个资产。
- `set -o pipefail` 下的 `| head`（见 §1.1）；任何 `tar … | head` 先落文件。
- `sudo` 建出来的目录/文件归 root → 收尾 `chown -R "$(id -u):$(id -g)"` 交还 runner（`out` 常忘）。
- 打 rootfs 前：按 `findmnt -R -n -o TARGET $TREE | tac` 卸载 chroot 挂载点（`tar` 卷进 `/proc` 曾卡 1 小时）；删 `/etc/pacman.d/gnupg`（socket）、`find -type s -delete`；`tar --one-file-system`；打包用 `--ignore-failed-read` 兜 0000 权限文件；分卷 ≤2 GB。
- 下载 resilience：`curl -C -` + 循环重试；kernel.org/audioreach 等外部源要 fallback（apt 包 / 固定 SHA fetch）；`--retry-all-errors`。
- kernel 构建：`package-chroma.sh`（ChromaOS）不在本手册范围；本手册的底座只复用了上游 release。若要自己编（kernel-direct）：交叉编 Image+modules，`KCONFIG` 追加板级 config（如 liuqin 的 `native-display.config` = KTZ8866=y），别把 `build`/`source` 塞进模块包。
- 构建产物里别泄露/依赖个人路径；本机触发用仓库里的 token 文件（有 actions:write 的那个），**不要写进文档/仓库**。

---

## 10. 换设备：要改哪些常量（清单）

| 项 | liuqin 值（示例） | 新设备要改 |
| --- | --- | --- |
| Zaviya 镜像/版本 | `zaviya-sm8550-1.5.0.img.zst`，p2 `start=1050624 sectors=29472768` | 若有该 SoC 版本：重新 `fdisk -l` 核对偏移/大小 |
| 内核 | `7.3.6-liuqin-fedora-…`（kit `4142bd5`） | 目标设备能启动的内核 Image + 同源模块 |
| DTB 源 | `$KERNEL_DIR/liuqin.dtb` | 你的 `<board>.dtb` |
| DTB 身份属性 | `qcom,msm-id`、`qcom,board-id`、`xiaomi,miboard-id` | 你厂商的 `miboard-id` 等（查 stock dtbo/上游） |
| 符号表来源 | v0.6.0 boot.img 的 DTB（1781 符号） | 目标设备**已验证可启动**的 boot.img 的 DTB |
| boot 头模板 | 上游 v0.6.0 `boot.img` | 同样：已验证过的 boot.img |
| bootargs | `kit/native-bootargs.txt`（`msm.liuqin_*`、`panel_novatek_nt36532.liuqin_*`…） | 你设备的 cmdline/quirks |
| 固件路径 | `qcom/sm8475/liuqin/*`、`novatek/liuqin/*`、`ath11k/WCN6855/*`、`qca/*` | 你 SoC 的路径/文件名（驱动 `request_firmware` 要的名字） |
| 分区/卷标 | `linux_root` / `linux_home` / `LIUQIN_ROOT` | 你自己的名字 + 改 init 的查找逻辑 |
| rootfs 文件 | `steam-install`、`sddm`、`gamescope-wayland`、`linux_root-v2` 等 | 检查 SteamOS 版本里是否同名 |
| 触控 | `NVTCapacitiveTouchScreen` + 矩阵 | 你的触摸 egdev 名、旋转矩阵 |
| 板级 overlay/tplg/UCM | `Xiaomi-Pad-6-Pro-tplg.bin`、`sm8450` | 改 SoC 目录/名字 |
| 三件套契约 | `liuqin-*`（kit 的契约是 liuqin 专属） | 若无 kit：自己产 `boot.img`+rootfs+安装器，或走手工 tar+只换 boot |
| workflow | `zaviya-build.yml`、`zaviya-bootimg.yml`、`kernel-direct.yml` | 复制改常量（名字、路径、release、分区） |

**搜索替换清单**：`grep -rn -i 'liuqin\|sm8475\|sm8450\|Xiaomi-Pad-6-Pro\|LIUQIN\|linux_root' scripts kit bundle firmware .github/workflows`。改完逐一确认每个命中是"设备常量"还是"通用逻辑"。

---

## 11. 坑速查表（现象 → 根因 → 修法）

| 现象 | 根因 | 修法 |
| --- | --- | --- |
| 黑屏、无 USB/ADB、无 fastboot | initramfs `switch_root` 失败（`SWITCH_RETURNED`），PID1 退出 → panic/无 console | 切根前 `mount --move /dev /proc /sys`；再 `exec busybox chroot /newroot /sbin/init` |
| 内核日志在屏幕停住，后面黑 | busybox switch_root 校验失败 / 根没找到 | 同上；看 `/var/log/liuqin-initramfs.log`；加 `loglevel=7` 去 quiet |
| 一直停在开机 logo/进不了内核 | ABL 不认 DTB | 加 `/chosen/bootargs`、`msm-id/board-id/miboard-id`、`__symbols__` sink |
| 内核起了但 DRM 黑（logo 灰→黑） | 背光没初始化 / backlight 驱动 =m | 补 backlight 服务（`liuqin-backlight`）；`CONFIG_BACKLIGHT_* =y` |
| 无 WiFi、无触控 | 内建驱动在 initramfs 就要固件，但固件只在 rootfs | 固件同时打进 initramfs；ath11k=模块时开机 depmod+modprobe |
| 触控多转 90°（Game Mode） | 旋转 shader 二次旋转 | 按会话写 `LIBINPUT_CALIBRATION_MATRIX="0 1 0 -1 0 1"`；Plasma 不要写 |
| Plasma 下触控多转 90° | 写死全局矩阵 | 只对 Game Mode 写，会话启动前完成 |
| gamescope 黑屏/永远起不来 | 用户级 `steamos-manager` 堵死；Steam 客户端未解包 | mask 用户级 steamos-manager；开机解包 `steam.tar.zst` |
| 只出画面没 UI | Steam 客户端 tar.zst 未解包 | `steam-install.service` |
| rootfs 装不上（inspect 失败） | manifest 不一致/权限不对/多出 `build` `source`/policy 版本 | §6 表；重跑 `inspect_package`；重生成 manifest |
| 真机充电不可用 | 没铺 board-overlay | 铺 board-overlay + enable 服务 + 权限归一 |
| `Too many levels of symbolic links` | `lib -> usr/lib` + `usr/lib/firmware` 环 | 去掉 firmware 软链，建实体目录再 rsync |
| `du/tar: Permission denied` | 固件池 0000 权限 | 源头 `sudo chmod -R a+rX`；打包 `--ignore-failed-read` |
| 构建脚本突然 exit 1（没有明显错误） | `set -o pipefail` + `cmd | head` 的 SIGPIPE；或 `zstd|dd` | 先落文件；看 `PIPESTATUS` / dd 退出码 |
| 下载 kernel.org/git clone 挂 | 网络/断流 | 断点续传 + retry；回退 apt 包 / 固定 SHA fetch |
| 模块加载失败/vermagic 不符 | Image 与 modules 不同源；kernel-direct 带 `-dirty` | 同 Release；关 `LOCALVERSION_AUTO` |
| 模块包 GB 级、manifest 超 4MiB | 把 `build`/`source` 打进去了 | 归一前删除；tar 用固定属主/时间 |
| 下游"莫名其妙"构建挂 | artifact 7 天过期 | kernel-out 发 Release；`kernel_release` 输入 |
| 刷 12 GiB rootfs 后 fs 坏（JBD2/坏目录） | fastboot 写大文件 | 平板上 `mkfs.ext4` + tar 解包 |
| `fastboot` 刷大镜像 `std::bad_alloc` | platform-tools 37.x | 用 30.0.5 |
| `mkfs`/`dd` `Operation not permitted` | Recovery 把 UFS 封成只读 | `blkro.py` 解锁 / kit 授权 |
| 写 misc 进 fastboot 无效 | ABL 不认 BCB `boot-fastboot` | 手动 音量下+电源 |
| 黑屏后 USB ADB 连不上 | Type-C 方向/未重插 | 重插 Type-C 或换方向 |
| 构建导出产物 owner=root 无法上传 | sudo 建目录 | 末尾 `chown -R $(id -u):$(id -g)` |
| `tar` 卡死 1 小时 | 打进了 /proc 挂载 | 打包前卸 chroot 挂载点；`--one-file-system` |
| `gh` 找不到 repo | `cd` 出仓库 | 加 `-R owner/repo` |
| Release 上传 504 | 1.5 GB 偶发 | `--clobber` 重试；分卷 ≤2 GB |
| rootfs 解包后 `/sbin/init` 不在 | 截断分区（扇区数错）/ tar 错误被 `|| true` 吞 | 核对 p2 偏移/扇区数；解包后校验文件 |

---

## 12. 本仓库参考文件

| 文件 | 作用 |
| --- | --- |
| `zaviya/fetch.sh` | Zaviya 整卡镜像 → p2 rootfs（含分区偏移常量） |
| `zaviya-build.yml` | 全量三件套流水线 |
| `zaviya-bootimg.yml` | 只出 boot.img 快速通道 |
| `kernel-direct.yml` / `kernel-publish.yml` | 备选内核构建/发布 |
| `kit/make-dtb.sh`、`kit/abl-symbols.py`、`kit/liuqin-abl-boot-overlay.dts` | ABL DTB 生成（bootargs/身份/符号） |
| `kit/pack-boot.py`、`kit/make-boot-img.sh`、`bundle/make-boot.sh` | boot.img 打包（头部模板复用） |
| `kit/make-initramfs.sh`、`bundle/init` | 最小 initramfs（busybox+固件）与切根 init |
| `scripts/fetch-runtime.sh`、`firmware/fetch-wifi.sh`、`scripts/fetch-frame.sh` | 底座模块/固件/WCN6855 |
| `scripts/normalize-modules.sh`、`bundle/prepare.sh` | 模块归一 + 安装器契约 |
| `scripts/configure-rootfs.sh` | chroot 内板级适配（mask/服务/用户/默认会话/触控/WiFi/背光） |
| `scripts/liuqin-*.sh` | 各板级调试/服务脚本（backlight/touch/wifi/usbnet） |
| `docs/status.md`、`docs/install.md`、`docs/first-boot.md` | 早期状态与首启清单（部分数据已过时，注意日期） |
| `zaviya-logs/liuqin-zaviya-boot-logs/README.md` | 首次真机黑屏排查（switch_root）与日志取证细节 |
| `HANDOFF.md` | 交接总览（含"已知坑"） |

---

## 附录：给执行 AI 的开场模板

```
你要把 Zaviya（SteamOS ARM）移植到 <设备名>（SoC <xxx>）。
先读 docs/zaviya-porting-pitfalls-ai.md（这是已经踩过的坑，不要重复踩）。
已知条件：
- 目标设备现有 Linux 底座：<内核版本/来源、boot.img 备份、模块/固件路径>
- 引导方式：<ABL/UEFI>；分区现状：<关键分区名与大小>
- 已验证可启动的 boot.img：<路径/Release>
- Zaviya 镜像：<下载地址与版本>
先做：
1) 列出目标设备要换的全部常量（对 §10 清单逐项填）；
2) 给出分步计划（只列“每次只改一件事”的验证步骤，先 boot.img 快速通道）；
3) 标出哪些结论是已验证的、哪些是你的假设；
4) 再开始改。
```
