# Arch Linux ARM + Steam（arch-steam 流水线）

在 liuqin-linux-kit 的 Arch Linux ARM 配方之上，把 Valve 的 arm64 Steam 客户端嫁进来，
内核/DTB/模块仍然用 kit 的 7.3.6。产物与 `steamos-kit` 同格式：`boot.img` + rootfs 分卷 + sha256。

## 为什么不是 `pacman -S steam`

Arch Linux ARM 的仓库里没有 aarch64 的 steam 包（`steam` 只有 x86_64），也没有
box64/FEX/Proton。Valve 目前唯一的 arm64 Steam 客户端在 Steam Frame 的 rootfs 里，
所以这里做的是「嫁接」而不是安装：

- `/usr/lib/steam`、`/usr/bin/steam`、`/usr/lib/steamos`、`/usr/share/steamos`
  从 Steam Frame `rootfs-A` 原样 rsync 进 Arch 树（`arch/steam-lift.sh`）；
- 补一个 `gamescope` 会话入口 `/usr/bin/liuqin-steam-session`（ALARM 的 gamescope 3.17）；
- 桌面文件放在 `/usr/share/applications/steam.desktop` 与 `/usr/share/wayland-sessions/steam.desktop`。

## 软件包清单怎么来的

`arch/packages.txt` 取自 kit 的 `build/rootfs/archlinuxarm-plasma.json`，去掉只有 kit
本地仓库才有的 6 个包：

```
paru  liuqin-folio-fw  liuqin-ksystemstats-gpu  liuqin-fingerprint
liuqin-pipewire-libcamera  obs-studio-plugin-liuqin-v4l2
```

再补 `gamescope`、`sudo`、`NetworkManager`、`vulkan-icd-loader`、`vulkan-mesa-layers`。
其余 84 个包在 Arch Linux ARM 的 core/extra 里都能直接装（2026-12 的仓库快照核对过）。

## 流水线步骤

`.github/workflows/arch-steam.yml`（`ubuntu-24.04-arm`，手动触发）：

1. 取 `kernel-out`（`kernel_run` 输入；用 `steamos-kit` 的内核 job 产物，带 `modules.tar`）
2. 取上游 v0.6.0 底包的固件（`scripts/fetch-runtime.sh`）
3. 装 kit 内核模块（`modules.tar`，strip 3 层 → `<release>/...`）
4. `arch/bootstrap.sh`：官方 `ArchLinuxARM-2026.08-aarch64-rootfs.tar.gz` → pacman → 软件包
5. `scripts/fetch-frame.sh` + `arch/steam-lift.sh`：从 Frame 取 Steam 客户端
6. 注入模块与固件、`arch/configure.sh`（fstab/hostname/steamos 用户/sshd/NetworkManager）
7. `kit/make-dtb.sh`、`kit/make-initramfs.sh`、`kit/make-boot-img.sh`
8. 打包 `arch-steam-liuqin-rootfs.tar.gz` 分卷

## 已知问题（第一次构建时踩到的）

| 现象 | 原因/修法 |
| --- | --- |
| pacman 报 `could not determine cachedir mount point` / 磁盘不足 | chroot 里要 `mount --bind $ROOT $ROOT`，并且有 `/etc/mtab`；同时关 `CheckSpace` |
| `Could not resolve host` | runner 的 `/etc/resolv.conf` 是符号链接，写死 DNS |
| `chpasswd: pam_chauthtok() failed` | chroot 里 PAM 拿不到用户，直接写 SHA-512 到 shadow |
| `usermod: user 'steamos' does not exist` | ALARM 自带 UID 1000 的 `alarm` 用户，先删再建 |
| 打包极慢 | 树里有 KDE + Steam 客户端 + 完整固件，gzip 时间长；下一版可以换 zstd 或裁固件 |

## 还没验证

- 真机启动、显示、Wi-Fi、音频一律未验证（与 `steamos-kit` 同一套内核/DTB）。
- 嫁接的 Steam 客户端能否在 Arch 的库版本上起来：未验证，可能要补 `steam-runtime` 的依赖。
- x86 游戏仍然跑不了（没有 FEX/Proton）。
