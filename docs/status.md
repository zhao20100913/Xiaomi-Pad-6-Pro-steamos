# 状态与风险（2026-12-05 更新）

## 已跑通（GitHub Actions 实测）

| 项 | 证据 |
| --- | --- |
| 整条流水线 | run [47506757723](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/actions/runs/47506757723) 成功：kernel + image 两个 job |
| 内核 | `7.3.6-liuqin-fedora-g6456425f8a7d`，kit 补丁 100 个，531 个 `.ko` |
| 内核来源 | liuqin-linux-kit `4142bd5`（Devbox/Nix，`--target kernel/modules`） |
| 用户态 | SteamOS 0.3.0 `VARIANT_ID=vr`，BUILD_ID `20260922.6152327`，树 9.8 GiB |
| rootfs 分卷 | tar.gz 5,013,326,408 B → 2 000 000 000 + 2 000 000 000 + 1 013 326 408 B |
| boot.img | 50,712,576 B；kit `Image` + 自建 ABL DTB + 50 MiB 固件 initramfs |
| ABL DTB | 234,970 B；导出 1781 个 sink 符号；`/chosen/bootargs` 为 kit native 参数；带 msm-id/board-id/miboard-id |
| Release | [v0.2.0-kit](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.2.0-kit) |

上面这些是构建事实；**设备上的启动还没验证**。

## 未验证

- 冷启动：ABL 是否接受我们合成的 DTB、内核 7.3.6 能否带起 SteamOS 用户态。
- 显示（msm/DPU + nt36532 面板）、Wi-Fi（WCN6855）、蓝牙、音频（WCD938x + ADSP）、
  触控、充电、指纹：只保证模块与固件在树里，没有真机日志。
- gamescope / Plasma 会话在 Adreno 730 上能否起。
- x86 游戏：Frame 镜像没有 FEX/box64/Proton，**当前跑不了**。

## 已知限制

| 限制 | 说明 |
| --- | --- |
| 安装路径 | 不是 kit 安装器/Rec 的 rootfs 契约（UFS 存储保护、boot 绑定都不匹配），走 `device/stage-steamos.sh` 两步安装 |
| 只读根 | SteamOS 原本 btrfs 只读 + A/B，这里铺成 ext4 可写单根；`steamos-update` 等已 mask |
| 分区名 | boot 里的 init 按 `PARTNAME=linux_root` 找根，stage 脚本负责改名 |
| Release 资产名 | 分卷带双后缀 `.part-00.part`；`parts.sha256` 里是相对名，stage 脚本按名下载 |

## 回退

- 刷回上游 v0.6.0 `boot.img`（`fastboot flash boot_a`）。
- 平板上 `sudo bash device/stage-steamos.sh --rollback` 把 `linux_root`/`linux_home` 名字换回。
