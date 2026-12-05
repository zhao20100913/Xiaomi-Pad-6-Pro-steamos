# 状态与风险（2026-12-05）

## 已验证

| 项 | 证据 |
| --- | --- |
| Steam Frame 镜像是 arm64、A/B-less 布局（esp/efi-A/rootfs-A/var-A/home），rootfs-A 为 btrfs 5 GiB | 本地解析 GPT + 上游 `fetch-frame.sh` 同源流程 |
| 内核 7.3.6 的板级补丁、DTB、native-bootargs 取自 liuqin-linux-kit 固定提交 | `kit_commit` 输入 |
| boot.img 头部模板 = 上游 v0.6.0 boot.img（v2，page 4096，kernel gz，dtb 224672 B） | 本地解出头部核对 |
| ABL DTB 生成链（bootargs 覆盖层 → 身份覆盖层 → 1781 个 sink 符号）在本机用小 DTB 跑通 | `kit/make-dtb.sh` 输出 1781 symbols、sink phandle |
| 上游 v0.6.0 DTB 已经是同一套 sink 方案（1781 个符号全指向 `liuqin-abl-overlay-sink`） | 反编译比对 |

## 未验证（真机为零）

- 整条 CI 流水线尚未在 GitHub Actions 上跑过（等仓库）。
- 内核 7.3.6 + SteamOS 用户态能否冷启动：未验证。
- 显示（msm/DPU + nt36532 面板）、Wi-Fi（WCN6855）、蓝牙、音频（WCD938x + ADSP）、
  触控、充电、指纹：未验证；只保证固件与模块在树里。
- gamescope / Plasma 会话在 Adreno 730 上能否起：未验证。
- x86 游戏：Frame 镜像没有 FEX/box64/Proton，**当前跑不了**。
- kit 的安装器/Rec 不能直接装这套 rootfs（rootfs 契约、UFS 存储保护、boot 绑定都不匹配），
  所以走 `device/stage-steamos.sh` 的两步安装。

## 风险与处置

| 风险 | 处置 |
| --- | --- |
| ABL 拒绝我们合成的 DTB | 保留上游 v0.6.0 `boot.img` 作为回退（`fastboot flash boot_a` 即可）；kit 的 `ABL_DTB02_IDS=1` 模式需要原厂 dtb-02，作为下一步 |
| initramfs 太大超过 boot 分区 | 上限 192 MiB；`make-initramfs.sh` 会打印体积，超了先裁固件 |
| 首次进桌面黑屏 | 默认 `debug_boot=1` 停 multi-user，用 TTY/SSH 看 `dmesg`、`systemctl --failed` |
| 格式化 linux_home 丢 Ubuntu /home | 安装前备份；`stage-steamos.sh --rollback` 可逆分区名 |
