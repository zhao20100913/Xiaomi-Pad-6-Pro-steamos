# SteamOS for Xiaomi Pad 6 Pro（liuqin）

把 **Valve Steam Frame 的 ARM64 SteamOS 用户态**装到小米平板 6 Pro 上，内核/DTB/启动参数
取自 [wkai343/liuqin-linux-kit](https://github.com/wkai343/liuqin-linux-kit)（Linux 7.3.6 +
板级适配，MIT）。整条装配在 GitHub Actions 上跑，产物是 `boot.img` + rootfs 分卷。

| 组成 | 来源 | 版本 |
| --- | --- | --- |
| 内核 / DTB / 模块 | liuqin-linux-kit | Linux 7.3.6，固定提交，99 个 liuqin 适配补丁 |
| 启动参数 | kit `device/native-bootargs.txt` | 含面板 60/90/120/144Hz 与探测顺序参数 |
| 用户态 | Steam Frame 官方恢复镜像 | `steamframe-oobe-repair-20260922.5153644-0.3.0`（arm64，SteamOS 0.3.0） |
| 固件 | 上游 [yzddmr6/xiaomipad-6pro-mainline](https://github.com/yzddmr6/xiaomipad-6pro-mainline) v0.6.0 底包 | GPU/Wi-Fi/BT/触控/DSP |
| boot 头部模板 | 同上 v0.6.0 `boot.img` | 地址字段已在 liuqin 真机验证 |
| ABL DTB | kit DTB + `kit/make-dtb.sh` | /chosen/bootargs、msm-id/board-id、1781 个 sink 符号 |

## 当前产物

- Release：[v0.2.0-kit](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.2.0-kit)
  （`boot-steamos-kit.img` + 3 个 rootfs 分卷 + sha256）
- 构建记录：run [47506757723](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/actions/runs/47506757723)
  （内核 `7.3.6-liuqin-fedora-g6456425f8a7d`，531 个模块；rootfs 5.01 GB）

## 流水线

`.github/workflows/steamos-kit.yml` 手动触发，两个 job 串行：

1. **kernel**（`ubuntu-24.04`，Devbox/Nix）：拉 kit 固定提交，`devbox run build --target kernel/modules`，
   产出 `Image`、`sm8475-xiaomi-liuqin.dtb`、`/lib/modules/<kver>`。
2. **image**（`ubuntu-24.04-arm`）：取 Steam Frame 镜像的 `rootfs-A`（btrfs）铺成目录树，
   注入 kit 模块 + liuqin 固件，chroot 做最小配置，打 `initramfs`（静态 busybox + 早探测固件）、
   用 kit 内核/DTB 出 `boot.img`，最后把 rootfs 打成 2 GB 分卷。

产物：`boot-steamos-kit.img`、`steamos-liuqin-rootfs.tar.gz.part-*`、各 `sha256`。

## 跑一次

Actions → **steamos-kit** → Run workflow：

- `kit_commit`：kit 提交（默认已固定）
- `frame_url`：Steam Frame 镜像
- `kernel_run`：复用某次运行的 `kernel-out`，跳过内核重编（迭代 rootfs 时用）
- `enable_ssh` / `debug_boot`：首启调试开关
- `release_tag`：填了才发 Release

## 另一条路线：Arch + Steam

`arch-steam.yml` 用 kit 的 Arch Linux ARM 配方（`arch/packages.txt`）装 KDE + gamescope，
再把 Valve 的 arm64 Steam 客户端从 Frame 镜像嫁进来，内核仍走 kit 7.3.6。
细节与踩坑见 [docs/arch-steam.md](docs/arch-steam.md)。

## 用 kit 安装器装（推荐）

`v0.4.0-kit-bundle` 起有 **kit 安装器格式的三件套**（`installer.img` + `boot.img` +
`rootfs.tar.gz` 分卷），已经过 kit 的 `inspect_package` 契约自检，安装走
`uv run --project installer installer/install-gui.py`。步骤见
[docs/kit-bundle.md](docs/kit-bundle.md)。

## 怎么装（旧的临时启动法）

见 [docs/install.md](docs/install.md)；首启排查按 [docs/first-boot.md](docs/first-boot.md)：先用上游 v0.6.0 装好 Ubuntu 双系统，再在 Ubuntu 里
`device/stage-steamos.sh` 把 SteamOS 铺到大分区并互换分区名，最后 PC 上
`fastboot flash boot_a boot-steamos-kit.img`。

## 已验证 / 未验证

见 [docs/status.md](docs/status.md)。当前：流水线与产物形态已跑通，**真机未验证**；
x86 游戏需要 FEX/Proton（Frame 镜像里没有）。

## 许可

本仓库脚本 MIT。内核与构建系统来自 liuqin-linux-kit（MIT）；SteamOS 用户态来自 Valve
的官方镜像，按其许可使用；boot 头部与固件来自 yzddmr6/xiaomipad-6pro-mainline。
