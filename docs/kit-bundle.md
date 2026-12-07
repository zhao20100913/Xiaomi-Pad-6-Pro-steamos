# 用 kit 的安装器装（v0.4.0-kit-bundle）

这一版不是「两步刷机」，而是 **kit 自己的安装流程**：`install-gui.py` + RAM 安装环境
（`installer.img`）+ 三件套。产物已经通过 kit 的 `inspect_package` 契约自检。

## 三件套

| 文件 | 大小 | 角色 |
| --- | --- | --- |
| `installer.img` | 65.9 MB | kit 的 RAM 安装环境（`build-native-installer.py` 产物，原名 `recovery.img`） |
| `boot.img` | 49.1 MB | 目标系统引导：kit 7.3.6 内核 + ABL DTB + 带契约的 initramfs |
| `steamos-kit-rootfs.tar.gz.part-00/01/02.part` | 2.0+2.0+0.54 GB | Arch Linux ARM + Plasma + gamescope + Valve arm64 Steam 客户端 |
| `SHA256SUMS` | — | 上述文件的摘要 |

## 准备

1. 电脑上装好 `uv`、Platform-Tools（adb/fastboot），平板已解锁。
2. 取 kit 仓库（安装器在这里）：
   ```sh
   git clone https://github.com/wkai343/liuqin-linux-kit.git
   cd liuqin-linux-kit
   ```
3. 下载本 Release 的全部文件到一个目录，并把分卷合并成 `rootfs.tar.gz`：
   ```sh
   mkdir -p bundle && cd bundle
   # 把 boot.img / installer.img / *.part / SHA256SUMS 放进来
   cat steamos-kit-rootfs.tar.gz.part-0*.part > rootfs.tar.gz
   sha256sum -c SHA256SUMS
   ```
   目录里最终应该是：`boot.img`、`installer.img`、`rootfs.tar.gz`。

## 安装

```sh
# 在 liuqin-linux-kit 根目录
uv run --project installer installer/install-gui.py --bundle /path/to/bundle
```

向导会做它原本对 Fedora/Debian 做的事：

1. 识别平板（已解锁的 Bootloader / 固定 Rec）；
2. 临时启动包里的 `installer.img`，建立 ADB 会话；
3. 读真实 GPT、选分区方案（可只装 Linux，也可与 Android 并存）；
4. 备份、确认、建分区、写 rootfs、绑定并写 `boot_a`；
5. 重启进新系统。

**重装、删除、格式化会清数据**，向导的确认页要看清楚再点。

## 这份 rootfs 与 kit 官方镜像的差别

| 项 | kit 官方 Fedora/Debian | 这个包 |
| --- | --- | --- |
| 用户态 | 发行版官方基础系统 | Arch Linux ARM + Valve arm64 Steam 客户端（从 Steam Frame 嫁接） |
| 内核 | kit 7.3.6 | 同一个 |
| 存储保护 | `liuqin-storage-guard` 真实脚本 + seal | **惰性桩**（文件形态满足契约，不做 UFS 封存；安装器不会为它做封存步骤） |
| 首次开机 | Plasma Setup | 直接进 systemd；`steamos`/`steamos`，默认 `multi-user.target`，SSH 与 NetworkManager 已开 |
| Wi-Fi | 原厂固件 | 缺 WCN6855 固件与 `bd_m81.elf` |
| x86 游戏 | — | 无 FEX/Proton，跑不了 |

## 回退

向导结束前会留在 Rec/Fastboot；装完不满意可以用同一个向导重装 Android 或别的 Linux。
`boot_a` 也可以刷回 kit 或上游的 boot.img。
