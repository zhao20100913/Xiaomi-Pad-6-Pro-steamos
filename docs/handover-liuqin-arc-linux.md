# 交接文档：Xiaomi Pad 6 Pro (liuqin) ChromaOS/FydeOS 移植 — ARC / Linux 容器排障

最后更新：2027-01-02 07:35 (CST) — 上一轮 AI 交接给下一轮 AI。
**最新构建（尚未上机验证）：镜像 `v0.7.77-chromaos-liuqin-fix8` + 内核 `v0.4.8-chromaos-kernel-736-arc`。**

---

## 1. 一句话现状

- 设备是小米平板 6 Pro（`liuqin`，SM8475），FydeOS v23.1（ChromeOS R1xx）+ Project ChromaOS 补丁 + 自编 7.3.6 内核。
- 主要遗留问题：**ARC（安卓容器）**、**Linux 容器**、**熄屏**、**充电慢**。
- Linux 容器：`v0.7.76` 日志里已能秒起（anchor 进程已跑、无需重新安装），但用户最后没明确确认终端可用。建议下次先确认。
- ARC：一步步从 netfilter/cgroup/binder/BTF 推进到 **显卡层**。`v0.7.75` 起容器不再因 vold 崩溃而 `reboot_on_failure` 关停；`v0.7.76` 卡在 SurfaceFlinger/gpuservice 崩溃，`v0.7.76` 的 minidump 里有明确证据：
  - `no suitable EGLConfig found, giving up`
  - 加载的 Mesa 是 `/vendor/lib64` 下 **旧 19,074,440 字节**的 `libgallium_dri.so`，而 ChromaOS 为 qcom-adreno 准备的 **新 20,565,768 字节** Mesa（支持 mainline `drm/msm` + Turnip）放在 STATE 的 `vendor_up` 里，**每次刷机首启都被 FydeOS 的 `md5_verify` 清掉**。
- `v0.7.77` 针对此：STATE 预置两个 `.md5` sidecar（保护 `vendor_up`/`root_up`）；内核补 `ASHMEM_COMPAT` + `xt_quota2`；ARC config 恢复 `/dev/ashmem` 与 `--create_tagged_ashmem`（对齐上游 ChromaOS 做法）。**还没上机验证。**

---

## 2. 仓、目录、工具

| 东西 | 位置 / 说明 |
|---|---|
| 我们的仓库 | https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos （`main`） |
| 本地仓库 | `/root/workspace/sk`，设备目录 `chromaos/device-xiaomi-liuqin/` |
| 上游 ChromaOS | 本地 clone `/root/workspace/chroma/ChromaOS`（commit `711bc85`，2026-12-10）；远端 `Project-ChromaOS/ChromaOS` |
| cros-container | https://github.com/Project-ChromaOS/cros-container —— 和 ChromaOS 内置副本 `common/cros-container/dev_image` 当时比对**完全一致**（diff 为空） |
| linux-chromaos | https://github.com/Project-ChromaOS/linux-chromaos （内核树 7.4-rc6、`chromaos-fydeos.config`、`drivers/misc/ashmem_compat.c`、`net/netfilter/xt_quota2.c`）；我们**不是**用它的内核树，而是用 kit 的 7.3.6 树 |
| ChromaOS 文档 | https://github.com/Project-ChromaOS/docs `04-containers-and-arc.md`、PORTING_GUIDE.md |
| 内核 kit | `/root/workspace/lk`（`wkai343/liuqin-linux-kit`，kit commit `4142bd5829048612daf828180d919181b603a689`） |
| 内核源码（本地） | `/root/workspace/km/linux736`（linux stable v7.3.6 + kit 补丁；无 `.git`，改完记得还原） |
| FydeOS 基础镜像 | `/root/workspace/dl/fydeos.zip` / `root3.img`（= `FydeOS-VMWare-v23.1-Preview1-arm64-com.zip` 转出来的 root 分区；CI 用同一个 URL） |
| ARC 基础镜像 | `/tmp/arc_system.img`（`system.raw.img`，squashfs）、`/tmp/arc_vendor.img`（`vendor.raw.img`，squashfs）、解包目录 `/tmp/vendx`（`unsquashfs -no-xattrs -d` 才能在此环境解出，默认会因 SELinux xattr 失败） |
| 日志（设备端） | `/mnt/host/chroma-liuqin/`（用户每次打包发来；主机上是 `sda37`） |
| 构建任务 | 两个 workflow 文件见下；用 GitHub API dispatch |

**环境注意**：这是 Android 手机上的 Ubuntu proot；bash 需要 `danger-full-access`（现在审批关闭，不要带 `sandbox_permissions`）。`/tmp` 有 ~400GB。连 github.com 的 release 资产下载常断；API 与 git push 通常可用。

### 2.1 构建 API 用法

- 仓库 token：在 `/tmp/gtok`；也可从 `git -C /root/workspace/sk config --get remote.origin.url` 里提取 `x-access-token:<tok>@`。
- Actions dispatch 用 `/root/.sp-token`（`Authorization: Bearer`）。
- 推送文件：`GET /repos/.../contents/<path>?ref=main` 取 `sha`（新文件无 sha）→ `PUT {message, content: base64, branch:"main", sha}` → 再 GET 校验。Python `urllib.request` 稳定（`requests` 会超时）。
- 看构建日志：`GET /repos/.../actions/jobs/<job_id>/logs`（带 token；`curl -L` 得纯文本）。

**kernel workflow**（`.github/workflows/kernel-chromaos-736.yml`）dispatches：
```json
{"ref":"main","inputs":{"kit_commit":"4142bd5829048612daf828180d919181b603a689","release_tag":"v0.4.9-chromaos-kernel-736-xxx"}}
```
产出 release 5 个资产：`Image`、`sm8475-xiaomi-liuqin.dtb`、`modules.tar.zst`、`kernel.release`、`SHA256SUMS.txt`。

**image workflow**（`.github/workflows/chromaos-build.yml`）dispatches：
```json
{"ref":"main","inputs":{"kernel_pkg_release":"v0.4.8-chromaos-kernel-736-arc","mode":"loopback","size_gb":"20","partlabel":"linux_home","imgpath":"/chroma-liuqin/fydeos.img","release_tag":"v0.7.78-chromaos-liuqin-fix9"}}
```
产出资产：`chroma-boot.img`、`fydeos.img.gz`（image release 有时多几个 sha 文件）。
- 时间：**镜像通常 6~15 分钟**；**内核正常 ~35 分钟，但 CI 排队可能几小时**（v0.4.8：00:14 派发 → 05:18 才出）。派发后要盯着（此前用 `/root/workspace/auto7*.sh` 这类脚本轮询 release 资产数再自动 dispatch 镜像）。
- **推送前务必核对**：本地 `/tmp/patch_cc.py`（生成 `chromaos-build.yml` 里 PYCC 补丁脚本的源）与 workflow 里的 heredoc 必须同步；改 cros-container 补丁时改 `patch_cc.py` 然后重新生成 workflow 里的 PYCC 块（历史上用脚本把 patch_cc.py 内容缩进 10 空格塞进 `<<'PYCC'`）。如果 `/tmp/patch_cc.py` 丢了，可从 workflow 的 heredoc 反向提取。

### 2.2 刷机步骤（给用户的标准话术，固定格式）

用户要求过：中文、简短；发链接 + 校验表 + 一个 `请刷 vX：` 文本块，块里包含：
1. `fastboot → fastboot boot installer.img → 拔插 USB-C → adb → 挂 /dev/sda37 到 /mnt/host`
2. `rm -f /mnt/host/chroma-liuqin/SKIPSTARTUP ; echo 0 > /mnt/host/chroma-liuqin/bootcount ; sync`
3. 推 `fydeos.img.gz`，设备内解压替换 `fydeos.img`（校验 21474836480 字节）
4. `umount`；`fastboot flash boot_a chroma-boot.img`；`fastboot reboot`
5. 开机测试（Linux：设置里装 Linux，首次约 4 分钟，**别中途关机**；ARC 等 1~2 分钟；短按电源键试熄屏）
6. 把 `/mnt/host/chroma-liuqin/` 除镜像外全部文件打包发回
（之后用户发来的就是 `fydeos-v<tag>-host-files.zip`，偶尔还有额外的 `cache-logs.zip`。）

---

## 3. 版本里程碑（关键改动）

| 版本 | 内核 | 关键改动 / 结果 |
|---|---|---|
| v0.7.70 | v0.4.2 | 此前修过 cgroup v1、arc 配置、ashmem 处理等；彼时 ARC 还起不来 |
| v0.7.71 | v0.4.3 | 加了一大批 netfilter/xtables（`NETFILTER_XT_NAT` 等） |
| v0.7.72 | v0.4.3 | 去掉开机音；ARC netd tc/xfrm 配置 |
| v0.7.73 | v0.4.5 | `--force-tablet-power-button`（熄屏）；Linux 容器补丁（resolv、断点续装 complete2、apt USTC、python3、用户名净化、chroot bind exec、anchor argv0 等）；ARC 加 `/dev/binderfs` 之外的东西 |
| v0.7.74 | v0.4.6 | ARC `/dev/binderfs` bind（修掉 `/dev/binder` 缺失 → vold 崩 → `reboot_on_failure` 关停容器）；Linux `ensure_user` 先 ensure_mounts；诊断：cros 快照提前(30/44/70/100)、过滤 kernel crash dump、livemsg；**但 BTF 没生效**（kit config `DEBUG_INFO_REDUCED=y`，BTF 依赖 `!REDUCED`） |
| v0.7.75 | v0.4.7 | 用 `scripts/config -d DEBUG_INFO_REDUCED` 后 **BTF 真生效**（`/sys/kernel/btf/vmlinux` 11MB）；ARC 跨过 binder/vold，进入 SurfaceFlinger 阶段；日志显示 Linux bootstrap 在装（用户 t≈224s 关机打断） |
| v0.7.76 | 仍 v0.4.7 | ARC 容器 `/dev/dri/card0→226:1(vkms)`、`card1→226:2(msm)`；Linux 去掉 locales/locale-gen，加 `debian13-cache`（SD/home 分区缓存，刷机后自动恢复）；抓 SF minidump；结果：**Linux 秒起**；ARC SF/gpuservice 仍崩，minidump 显示 EGLConfig 失败，Mesa 是旧 19MB 版 |
| **v0.7.77** | **v0.4.8** | **STATE 预置 `.vendor_build.prop.md5` + `.root_system_build.prop.md5`**（防 FydeOS `md5_verify` 清掉 `vendor_up` 新 Mesa）；内核补 **`CONFIG_ASHMEM_COMPAT=y`**（ashmem_compat.c 来自 linux-chromaos）和 **`CONFIG_NETFILTER_XT_MATCH_QUOTA2=y`**（xt_quota2.c 来自 linux-chromaos）；ARC config 恢复 `/dev/ashmem` 设备 + `--create_tagged_ashmem` prechroot 钩子；新诊断（gpu/ashmem、vendor_up、container Mesa 大小、sf proclog/eventlog）。**尚未验证。** |

Release 链接：
- v0.7.77: https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.77-chromaos-liuqin-fix8
  - `chroma-boot.img` 64,765,952 B sha256 `b619bbd5b597466f2d6dfdeed1b18b58b433f6f4772f5e47e0f3af6b5ef0eed7`
  - `fydeos.img.gz` 1,675,297,469 B sha256 `c6419870821ec43394a91cc7c48de2e2400ce8cd430d3111c04eaa1cbf6660e6`
- v0.4.8 kernel: `Image` 87,357,952 B sha256 `93571eae64ff6d546033f4e47a254127e590d4cd86f36b05ce02be1689c4a4d7`

---

## 4. 关键根因链与修复细节

### 4.1 ARC（Android 容器）

历史坑（按出现顺序，都已修）：
1. cgroup v1 / cpuset（`CONFIG_MEMCG_V1`、`CONFIG_CPUSETS_V1`）——v0.4.1 前。
2. netfilter/DNAT（`CONFIG_NETFILTER_XT_NAT=y` 等）——v0.4.5 前。
3. **`/dev/binder` 缺失**：FydeOS ARC system 镜像的 `system/etc/init/hw/init.rc` 会把 `/dev/binderfs/binder` 等 symlink 成 `/dev/binder`；但 ChromaOS 的 `patch_android_config()` 只把宿主 binderfs 绑到 `/var/run/arc/binderfs`、删掉 legacy `/dev/binder` 设备项 → 容器里 `/dev/binder` 不存在 → vold SIGABRT（`vold: Failed to opendir`）→ `reboot_on_failure` → Android init 关容器 → 容器每 10~20s 崩一次 → session_manager `Stopping all sessions`（这就是早期“熄屏回登录/桌面崩”的真相）。
   **修**：我们的 config.json 在 `/dev` tmpfs 之后加 mount：`{"destination":"/dev/binderfs","type":"bind","source":"/dev/binderfs","options":["bind","rw"]}`（宿主 `/dev/binderfs` 由 ChromaOS `common/rootfs/etc/init/binderfs.conf` 挂载）。
4. **BTF**：FydeOS ARC 的 ARC `bpfloader_cheets` 注释要求宿主提供 `/sys/kernel/btf/vmlinux`（否则 netd BPF 起不来，`Could not restart 'netd'`）。BTF 依赖 `!DEBUG_INFO_REDUCED`，而 kit 的 `linux-7.3-preserve.config` 是 `CONFIG_DEBUG_INFO_REDUCED=y`；CI 里还必须在 olddefconfig 前装 `dwarves`(pahole≥1.22)。workflow 已加 `scripts/config -d DEBUG_INFO_REDUCED` + `dwarves`。
5. **显卡**（当前主战场）：
   - 宿主 DRM 实际编号（dmesg）：minor0=`simpledrm`(card0，仅 KMS)，minor1=`vkms`(card1，**renderD128**)，minor2=`msm`(card2，**renderD129**)。
   - ChromaOS 的 device.yaml 约定是“container card0=vkms, card1=硬件”，于是我们把容器设备项做成：`/dev/dri/card0 = 226:1`（宿主 vkms）、`card1 = 226:2`（宿主 msm），并保留 renderD128/129/130。`device.yaml` 的 `android.dri_devices` 也同步成 `(226,1,card0),(226,2,card1)`。
   - **真正致命点**：FydeOS 的 ARC 启动脚本（FydeOS 根文件系统里的 shell 脚本，含 `OVERLAYS=/mnt/stateful_partition/unencrypted/android`、`CLEAN_ARC_OVERLAY` 等串）用 overlayfs 组装 Android root 与 vendor：
     - lower: `.../android/root`（system.raw.img）、`.../android/vendor`（vendor.raw.img）
     - upper/work: `root_up`/`root_work`、`vendor_up`/`vendor_work`；merged: `root_rw`/`vendor_rw`
     - 启动时 `md5_verify()` 检查 **`.root_system_build.prop.md5`** / **`.vendor_build.prop.md5`**（位于 `/mnt/stateful_partition/unencrypted/android/`），不存在或校验不过就 `clean_overlay_folders` → **`rm -rf vendor_up root_up ...`**。
     - ChromaOS 的 qcom-adreno 方案把新 Mesa 放进 STATE：`state/unencrypted/android/vendor_up/lib64/{libgallium_dri.so, egl/libEGL_mesa.so, egl/libGLESv1_CM_mesa.so, egl/libGLESv2_mesa.so, hw/vulkan.APPLESILICON.so, hw/vulkan.cheets.so→…}`，但**没有**放 md5 sidecar → 每次刷机首启被清掉 → 容器继续用 vendor.raw.img 里的**旧 Mesa**（不支持 mainline `drm/msm`）→ SurfaceFlinger `EGLConfig` 全无 → `no suitable EGLConfig found, giving up` → SF/gpuservice SIGABRT 循环。
   - **修（v0.7.77）**：在 `chromaos/device-xiaomi-liuqin/state-overlay/` 放：
     - `.vendor_build.prop.md5` 内容 `b4c0fc850a5eaaf6adec26b3226e45f8  /mnt/stateful_partition/unencrypted/android/vendor/build.prop\n`
     - `.root_system_build.prop.md5` 内容 `554e7db96794ae817db2a33e48f83fbe  /mnt/stateful_partition/unencrypted/android/root/system/build.prop\n`
     （md5 来自 FydeOS v23.1 基础镜像：`vendor.raw.img` 的 `build.prop`、`system.raw.img` 的 `system/build.prop`；**FydeOS 基础镜像升级后要重算**。）
   - **还需补的内核项（对齐 linux-chromaos `arch/arm64/configs/chromaos-fydeos.config`）**：
     - `CONFIG_ASHMEM_COMPAT=y`（驱动文件 `drivers/misc/ashmem_compat.c`，Kconfig/Makefile 一起加；提供 `/dev/ashmem`）
     - `CONFIG_NETFILTER_XT_MATCH_QUOTA2=y`（`net/netfilter/xt_quota2.c` + Kconfig/Makefile；此前 CFG 里写过但树里没这文件，被 olddefconfig 静默丢掉）
     - v0.7.77 workflow 会在编译前从 `Project-ChromaOS/linux-chromaos` 下载这两个 .c 并 patch Kconfig/Makefile；`CONFIG_ASHMEM_COMPAT=y` 已在 CFG 中。
     - 上游 `chromaos-fydeos.config` 里还有 `CONFIG_RUST=y` + `CONFIG_ANDROID_BINDER_IPC_RUST=y`（我们没开；主线 binderfs 目前够用，暂不需要）。
     - ARC config 已恢复原厂 FydeOS 的 `/dev/ashmem` 设备项（`type c, major 10, dynamicMinor: true, fileMode 438`）与 prechroot hook 参数 `--create_tagged_ashmem`（**之前我们误删了，别再删**）。注意 FydeOS 的 arc-setup 会为 prechroot 创建 `/dev/ashmem<boot_id>` 之类的 tagged 节点（`--create_tagged_ashmem`），所以 host 必须先有 `/dev/ashmem`（即 ashmem_compat 驱动）。
   - 注意 ChromaOS `patch_android_config()` 在构建时还会改 config.json：删 legacy `/dev/binder,hwbinder,vndbinder`、加 `/var/run/arc/binderfs`、把 `/sys/fs/bpf` → `/run/arc/bpf`、`/config/sdcardfs` → `/run/arc/sdcardfs_stub`、按 device.yaml 注入 `dri_devices`（已有则跳过）。我们 overlay 里的 config.json 会被它继续加工。
   - 排查到这一步时 SF 仍崩的下一个可查点：
     - `extra-30.txt` 里 `--- gpu/ashmem` 段：容器 `vendor/lib64/libgallium_dri.so` 大小应是 **20565768**（新）；旧的是 19074440。`/proc/<arcpid>/root/dev/ashmem*` 是否出现。STATE 里 `vendor_up` 是否还在。
     - `sf-latest.proclog` / `.eventlog`（v0.7.77 起会复制）里有 logcat 行；`sf-latest.dmp` 可 `strings` 搜报错。
     - `ro.hardware.egl`（vendor init 的 `init.gpu.rc` 有 `setprop ro.hardware.egl mesa`，日志曾报 `Read-only property was already set`——确认实际值 & 谁先设的；host-generated build.prop 在 `/run/arc/host_generated/`）。
     - 若 `vendor_up` 仍被清（容器 Mesa 仍 19MB）：核对 sidecar 文件内容/路径、`md5sum` 实测 `state/vendor/build.prop`；必要时直接 patch FydeOS 启动脚本的 `clean_overlay_folders`/`md5_verify`（该脚本在 FydeOS rootfs 里，可用 `grep -a "CLEAN_ARC_OVERLAY" root3.img` 找文件内容；**尚未定位其文件名/路径**）。
   - 其它已知但次要的 ARC 症状（v0.7.75/76 日志）：`Could not find 'android.hardware.audio@6.0::IDevicesFactory'/IEffectsFactory`（ARC 音频 HAL 没起来；可能需要给容器挂 `/dev/snd` 或在 kernel/rootfs 补音频支持；启动 SF 不需要它）；`init: failed to set pid ... ioprio` 噪音。

### 4.2 Linux 容器（ChromaOS `cros-container`）

- 组件：`$CHROMA/ChromaOS/common/cros-container/dev_image` 被 ChromaOS 构建安装到 STATE `dev_image/`；镜像构建时 via workflow PYCC 块改写 `common/cros-container/dev_image/lib/cros-container/{container_mgr.py,cros_containerd.py}`（补丁源 `/tmp/patch_cc.py`）。
- 修过的点（都在 PYCC 补丁里）：
  1. `resolv.conf` 若是 symlink 先解成真实文件。
  2. bootstrap 断点：`etc/cros-bootstrap.complete2` 标记，装完才写；未完成时续装不重下 tar。
  3. chroot 执行 `/bin/bash`：stateful 分区 noexec → 用 `mount --rbind` 到 `/run/cros-bootstrap` 并 `remount,exec,dev,suid`。
  4. anchor：`exec -a cros_anchor /usr/bin/python3` 让进程名正确；apt 里加 `python3`；anchor stderr 重定向到 `/var/log/cros-containerd.log`。
  5. APT 源改 USTC（`mirrors.ustc.edu.cn`）；用户名净化（非 `[a-z][a-z0-9_-]{0,31}` → `chronos`，`SetUpLxdContainerUser`/`SetUpVmUser`/`load_state`）。
  6. `ensure_user()` 里 chroot 前若 `ROOT_MNT` 未挂载先 `ensure_mounts()`（首次 `chroot /run/cros-debian13 /bin/bash` ENOENT 就是没挂载）。
  7. 去掉 `locales` 与 `locale-gen`（`LANG=C.UTF-8`）缩短安装。
- `chroma-jobs.conf` 的缓存逻辑：`$SD/debian13-cache`（SD 是 `/mnt/host/chroma-liuqin`，持久）——若 cache 有 `rootfs/` 且 state 缺 `complete2`，启动即 `cp -a` 恢复；安装完成后在指定 i 值（10,20,30,40,60,80,100,120,150,...）把 state 的 `debian13` 存到 cache（只在可用空间 >4GB 时）。
- 状态（v0.7.76 日志）：`debian13-cache` 已生成，state 启动即恢复，`/run/cros-container-anchor.pid` 和 `unshare … cros_anchor` 进程存在，`vm`/容器流程无报错。**待用户确认终端是否真能用**。若不可用，看 `cros-*.txt` 里 `--- cros-containerd.log`、`--- procs`、`--- state`，常见方向：`nsenter`/`/proc/<anchor>/root`、`vsh`（DLC termina-dlc 桥）、D-Bus 接口（`VmCicerone`/`VmConcierge`）。`bin/vsh` 由 ChromaOS 安装到 `/usr/bin/vsh`（4755）。
- 注意：`chroma-jobs` 的缓存恢复是在启动早期（t≈1s）做的，Chrome 还没起来，安全；但如果 cache 正在写（一次 `cp -a`），别在同一时刻被刷机/断电（概率低）。
- 首次安装仍要下载 86MB rootfs + apt（约 3~4 分钟），用户很容易在期间关机——交接时要提醒。

### 4.3 熄屏（电源键）

- 设备无 EC / 无键盘，Chrome 按 clamshell 处理；FydeOS 的 session_manager 给 Chrome 传了 `--aura-legacy-power-button`（我们通过 chrome_dev.conf 追加的 `--force-tablet-power-button` 也在 v0.7.76 的 Chrome 命令行里验证到：`--force-tablet-power-button --ignore-gpu-blocklist --enable-gpu-rasterization` 都在）。
- 已加：`device.yaml chrome.add_flags` 里加 `--force-tablet-power-button`（预期短按 <0.5s = 熄屏+锁屏；长按 = 菜单）。
- **未确认是否生效**；风险是 `--aura-legacy-power-button` 与它冲突（FydeOS session_manager 二进制含这两个字符串，按设备类型选一个；需要时 patch session_manager 参数选择，或找方法移除 aura-legacy 参数）。看 `chrome args`（extra-*.txt 的 `--- chrome cmdline`? 目前只抓了 chrome 进程前 4 条，常是 renderer；也可看 session_manager 的 `Running browser /opt/google/chrome/chrome ...` 日志行，里含完整 flags）。
- 用户之前描述：按电源键弹菜单（锁定/关机/重启），选“锁定”后进密码页而不是熄屏。v0.7.76 后没再收到明确反馈。

### 4.4 充电

- 能充但慢：`qcom-battmgr-usb` 5.06V / 0.4A SDP，`USB_TYPE=Unknown [SDP]`，没有 PD 协商（type-c partner 属性缺失）。dmesg 有 `pmic-glink: Failed to create device link … supplier 3-0042`（fsa4480 mux 驱动是 `=m` 没加载）。
- 未动手的候选：内核开 `CONFIG_TYPEC_TCPM=y`、`CONFIG_TYPEC_QCOM_PMIC=y`、`CONFIG_TYPEC_MUX_FSA4480=y`（或把相关模块放进 early modules/initramfs），检查 `CONFIG_UCSI_PMIC_GLINK`；看 `lsmod`/`/sys/class/typec/port0*`。优先级低（能充）。
- 之前诊断确认：`qcom-battmgr-bat` 状态 Charging、Fast、MAX 电流 -1.358A 等；capacity 正常。

### 4.5 开机音

- v0.7.72 起已去掉（`chroma-klog`、cras 相关配置改动），非当前重点。CRAS / UCM 配置在 rootfs-overlay 里仍有。

---

## 5. 诊断体系（`chroma-jobs.conf`）

设备路径 `/mnt/host/chroma-liuqin/`（由主机分区挂到 `/mnt/host`；`chroma-jobs` 里 `SD=/mnt/chroma_host/chroma-liuqin`，退回 `/mnt/windata`）。`chroma-jobs` 由 upstart `start on startup` 启动，脚本 `set +e`，`i` 每 2s 递增到 900（30 分钟）。

| 文件 | 何时 | 内容 |
|---|---|---|
| `jobs.txt` | 每 2s | `i= t= wall_uptime ui/bs/lock/cgroups/boot-splash` 状态 |
| `livemsg.txt` | 每 2s | `tail -n 5000 /var/log/messages` 过滤 arc/session_manager/chrome/powerd/shutdown/…，再滤掉 kernel 崩溃栈；用于抓关机/崩溃前最后消息（原子 mv 写入） |
| `dmesg-<i>.txt` | 18..36,40,45,... | `dmesg` 快照 |
| `uilog-<i>.txt` | 8|11|14|…（见 conf） | 声卡、cras 日志、ucm、`ui.LATEST`、`chrome.LATEST`、**过滤后的 messages 24KB**（已滤 kernel 栈行） |
| `cros-<i>.txt` | 30|44|70|100|150|180|… | `cros-containerd.log` 尾部 12KB、`--- runtime`（/dev/kvm、anchor pid、/run/cros-debian13 列表）、`--- procs`、`--- binderfs`、`--- state`、chrome/crostini 相关 messages |
| `extra-<i>.txt` | 20|30|44 | 声卡/alsa、powerd、**iptables 直接测试**、chrome_dev.conf、chrome cmdline、**dri / chrome runtime(/run/chrome 含 wayland-0) / arc dev（经 `/proc/<arc init>/root/dev/*`）/ crashmeta+复制 sf-latest.dmp(meta/proclog/eventlog)/ gpu/ashmem（STATE vendor_up、容器 Mesa 大小、/dev/ashmem）/ btf-bpf-arc / df** |
| `craserr-*`、`crasretry-*`、`select-*`、`crasmsg-*`、`evdev*`、`nvt.log`、`probe-*` 等 | 周期 | 触摸/CRAS 诊断（早期问题遗留） |
| `debian13-cache/` | 缓存 | Linux 容器缓存（会随 zip 单独/一起发） |

**重要陷阱**：
- 这些文件**不清理**，旧启动的文件会残留：比如 `cros-150.txt` 可能来自几天前。最新启动只保证写到它跑到过的 i。判断某文件是否本次：看文件内 messages 时间戳（如 `2027-01-01T15:5x`）或 `jobs.txt` 最后一个 `i=0` 段之后的 `t=`。用户供电中断/关机后，`uilog/extra/cros` 可能没到最新 i。
- `messages` 里 kernel 崩溃寄存器 dump 很吵；uilog 的 messages 已过滤，livemsg 也已过滤。但旧文件（如 uilog-140）可能还是旧内容。
- `extra-*.txt` 的 `chrome cmdline` 只 `head -4`，经常抓到 renderer/rsyslogd（`rsyslog.chromeos` 也含 chrome 字样！`*chrome*` 匹配）；真正的浏览器参数要看 session_manager 打印的 `Running browser /opt/google/chrome/chrome ...`（uilog messages）。
- `cros-*.txt` 的 `--- state` 里可看 `complete2` 是否存在（目前不直接列出 marker；看 `/mnt/stateful_partition/debian13/rootfs` 日期/内容）。
- 设备里 `/dev/ashmem*` 是 ashmem_compat 建的；v0.7.77 才应有。
- `sf-latest.dmp`（v0.7.76 起）308KB 左右；可直接 `strings` 找报错。

---

## 6. 下一次（v0.7.77 上机）验证清单

1. 用户刷 v0.7.77 后（如愿意），重点看日志：
   - `extra-30.txt`（i=30 ≈ t=60s）的 `--- gpu/ashmem` 段：
     - 宿主 `/dev/ashmem*` 是否存在；
     - `/mnt/stateful_partition/unencrypted/android` 下 `vendor_up/lib64` 是否有新 Mesa（20565768B），两份 `.md5` sidecar 内容；
     - 容器 `/proc/<arcpid>/root/vendor/lib64/libgallium_dri.so` 大小是否 **20565768**（新）而非 19074440（旧）；
     - 容器 `/dev/ashmem*` 是否出现。
   - `uilog-*.txt` / `livemsg.txt` 里 SF/gpuservice 的 `Received crash notification`、`no suitable EGLConfig` 是否消失；`init: Service with 'reboot_on_failure'` 是否不再出现。
   - 若 SF 仍崩：看 `sf-latest.proclog` / `.eventlog` 的 logcat 行与 dmp 字符串。
2. Linux：看 `cros-70/100.txt` 是否秒起 anchor；用户确认终端是否可用。若不可用按 §4.2 排查。
3. 熄屏：用户短按电源键结果（菜单？熄屏？）；如不对，查 `--aura-legacy-power-button` 冲突。
4. 充电：可让用户贴 `lsmod`/typec 信息（目前未重点）。

---

## 7. 已知文件清单（repo 里的关键改动，供排查）

- `chromaos/device-xiaomi-liuqin/device.yaml`
  - `boot.early_modules: [ath11k, ath11k_pci]`
  - `android.dri_devices`: `(226,1,/dev/dri/card0)`, `(226,2,/dev/dri/card1)`
  - `chrome.add_flags`: `--ignore-gpu-blocklist`,`--enable-gpu-rasterization`,`--force-tablet-power-button`
- `chromaos/device-xiaomi-liuqin/rootfs-overlay/opt/google/containers/android/config.json`
  - mounts: `/dev/binderfs` bind（在 `/dev` tmpfs 之后）；其余来自 FydeOS 原 config（`/data/dalvik-cache`、`/vendor`、`/var/run/chrome`、`/sys/fs/bpf`、cgroup 等）
  - devices: 在 FydeOS 原列表上加了 `/dev/dri/card0(226:1)`、`/dev/dri/card1(226:2)`；有 `/dev/ashmem`(10,dynamicMinor)；保留 renderD128/129/130、dma_heap、rga、binder…（legacy binder 三项构建时会被 ChromaOS 删）
  - hooks.prechroot: `arc-setup --log_tag=arc-setup-prechroot --create_tagged_ashmem --mode=pre-chroot`
- `chromaos/device-xiaomi-liuqin/state-overlay/`
  - `.vendor_build.prop.md5`、`.root_system_build.prop.md5`（v0.7.77 新增）
- `chromaos/device-xiaomi-liuqin/rootfs-overlay/etc/init/chroma-jobs.conf`（诊断 + Linux 缓存，见 §5）
- `chromaos/device-xiaomi-liuqin/rootfs-overlay/usr/share/policy/iptables-seccomp.bpf.policy`（8 字节 allow-all BPF：hex `060000000000ff7f`——注意：patchpanel 加载它；v0.7.73 后是否仍在用未验证）
- `.github/workflows/chromaos-build.yml`（含 PYCC cros-container 补丁块、ARC 配置/CHROMA 版本、内核 pkg 输入、`--encrypted_stateful` 处理、chrome_dev.conf add_flags 等）
- `.github/workflows/kernel-chromaos-736.yml`（CFG heredoc、ashmem/xt_quota2 补丁步骤、`dwarves`、`scripts/config -d DEBUG_INFO_REDUCED`）
- 文档：`docs/zaviya-porting-pitfalls-ai.md`（Zaviya 移植坑，上一阶段写的，与当前无关但可参考流程）。

## 8. 内核配置要点（当前 workflow CFG）

- 基座：`kit/build/kernel/configs/linux-7.3-preserve.config` + `native-display.config` + `debian.config` + `custom-zram.config`
- 之后：`scripts/config -d LOCALVERSION_AUTO`、`-d DEBUG_INFO_REDUCED`，然后 heredoc CFG（`CONFIG_NETFILTER_XT_NAT=y`、IP/IP6 tables、XT match/target 大全、conntrack/nat、nft、bridge netfilter、arc netd 的 XFRM/TCPM?（tc/xfrm）、`CONFIG_DEBUG_INFO_BTF=y`、`CONFIG_FS_VERITY=y`、各种 QUOTA/TRACING/DM/CRYPTO/NULL_TTY/HOTPLUG/GPIO/BLK_DEV_RAM/QCOM_WDT/DRM_VKMS/CGROUP_V1/NETFILTER_XT_MATCH_QUOTA2=y`、`CONFIG_ASHMEM_COMPAT=y` …）。
- **经验**：CFG 里写了树里没有的符号（如之前的 QUOTA2、或依赖不满足的 BTF）会被 `olddefconfig` 静默丢弃。改完 CFG 要在本地用假 `pahole` 验证（`PATH=/tmp/fakebin:$PATH`，fake pahole 输出 `v1.25` + 复制成 `aarch64-linux-gnu-pahole`；因为 Makefile 里 `PAHOLE=pahole`）并跑：
  `cd linux736 && PATH=/tmp/fakebin:$PATH make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- O=/tmp/kcN olddefconfig`
- 注意 `linux-chromaos` 的 `chromaos-fydeos.config` 里是 `# CONFIG_DEBUG_INFO_BTF is not set`（上游不用 BTF），但 FydeOS ARC 的 bpfloader_cheets 依赖 `/sys/kernel/btf/vmlinux`；我们保留 BTF（v0.4.7+ 生效）。别被上游 fragment 覆盖掉。
- 编译用 `scripts/package-chroma.sh --device-dir "$RUNNER_TEMP/device" --dtb qcom/sm8475-xiaomi-liuqin.dtb --out-dir "$RUNNER_TEMP/kbuild" --skip-config --cross aarch64-linux-gnu-`。
- 交叉工具链 apt 依赖里已含 `dwarves`；`ashmem_compat.c` 与 `xt_quota2.c` 由 workflow 从 linux-chromaos 下载并 patch Kconfig/Makefile（本地树已还原干净，未保留补丁）。

## 9. 开发/验证注意

- **不要**再把 `/dev/ashmem` 设备项或 `--create_tagged_ashmem` 从 ARC config 删掉（我上一轮误删过；v0.7.77 已恢复，前提是内核 ashmem_compat 在）。
- **不要**把 `--force-tablet-power-button` 从 device.yaml 删掉；如果熄屏不对，先查和 `--aura-legacy-power-button` 的冲突。
- **不要**在用户首启时让其关机（Linux 安装 3~4 分钟；缓存还没建立）。可用 `debian13-cache` 之前的状态。
- 状态分区（`/mnt/stateful_partition` 等，在 `fydeos.img` 里）每次刷机都会重置；`/mnt/host/chroma-liuqin`（sda37）会保留（所以日志/缓存会跨刷机残留）。注意缓存 dir 可能随日志 zip 变很大，用户可能单独打包。
- 检查最新代码时**先读远端 main**（本地可能有未提交改动；`git status` 有历史遗留的 M 文件）。
- 构建产物/发布后要用 API 确认 assets 全（image：≥2；kernel：≥4），再回复用户。
- 用户状态：已连续 20+ 轮失败，非常疲惫和生气，要求“效率”；回复务必**短**、给**明确结论/证据**、别反复说“正在构建”除非已给链接；没有把握时不要让他刷机。用户会主动发 `fydeos-v…-host-files.zip` + 有时 `cache-logs.zip`，解析用 Python `zipfile` 解到 `/tmp/<ver>`。

## 10. 快速日志解析代码（示例）

```python
import zipfile, pathlib
z = zipfile.ZipFile('/path/to/fydeos-vX-host-files.zip')
for i in z.infolist():
    if i.is_dir(): continue
    p = pathlib.Path('/tmp/vNN')/i.filename.strip('/')
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(z.read(i))
```
看最新启动范围：`jobs.txt` 最后一个 `i=0` 段。看关键：`grep -a "Received crash notification\|reboot_on_failure\|Could not restart 'netd'\|Binder driver\|no suitable EGLConfig" /tmp/vNN/chroma-liuqin/*.txt`；`sf-latest.dmp` 用 `strings -n 6` 搜 `EGL|Mesa|wayland|ashmem|abort` 等。

## 11. 上游/参考资料

- Project-ChromaOS/ChromaOS（内嵌 `common/cros-container`、`common/patchers.py` `patch_android_config()`、`soc/qcom-adreno/{rootfs,state}`、`tools/chroma-build.py`）
- Project-ChromaOS/cros-container（与 ChromaOS 内嵌版当时一致）
- Project-ChromaOS/linux-chromaos（`arch/arm64/configs/chromaos-fydeos.config`、`drivers/misc/ashmem_compat.c`、`net/netfilter/xt_quota2.c`、`scripts/package-chroma.sh`）
- Project-ChromaOS/docs `04-containers-and-arc.md`（ARC 部分只讲 binderfs/bpf/sdcardfs/vkms，没有提 `vendor_up` 的 md5 清理，额外踩坑记录在本文件）
- FydeOS 基础镜像：`https://download.fydeos.io/v23.1/FydeOS-VMWare-v23.1-Preview1-arm64-com.zip`
