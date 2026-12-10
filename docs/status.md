# 状态与风险（2026-12-10 更新）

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

## boot.img 解剖（CI 实测）

```
size 50712576  page=4096  header=v2
kernel  19573288 (gzip)   ramdisk 30892296   dtb 234970
dtb: bootargs=kit native  msm-id/board-id/miboard-id 齐全
     __symbols__ 1781 条，sink 节点在，simple-framebuffer 在
initramfs: /init 在，362 个固件条目
```

initramfs 里的关键固件：

| 固件 | 状态 |
| --- | --- |
| GPU `qcom/sm8475/liuqin/a730_zap.mbn` | 在 |
| DSP `qcom/sm8475/liuqin/adsp.b01…` | 在（68 个） |
| 触控 `novatek/liuqin/novatek_nt36532_m81_fw_csot.bin` | 在 |
| 蓝牙 `qca/hpbtfw21.tlv`、`qca/hpnv21g.bin` | 在 |
| Wi-Fi `ath11k/WCN6855/hw2.0/*` | **不在**：上游 v0.6.0 底包里就没有这份固件 |
| 法规库 `regulatory.db(.p7s)` | **不在**：底包放在 `/lib/firmware/` 顶层，initramfs 没取 |
| 音频 topology `qcom/sm8450/Xiaomi-Pad-6-Pro-tplg.bin` | **不在**：kit 是构建时生成的 |

结论：**Wi-Fi 与音频这一轮大概率起不来**；显示/GPU/触控/蓝牙的固件是齐的。
补的路径已经清楚：按 kit 的 `build-initramfs.sh` 把 WCN6855 固件（linux-firmware）
和原厂 `bd_m81.elf`（board.bin）放进 `ath11k/WCN6855/hw2.0|hw2.1/`，法规库放
`lib/firmware/` 顶层，tplg 从 kit 的 `out/audio-topology` 取。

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

## ChromaOS / FydeOS（2026-12-10 新增）

| 项 | 事实 |
| --- | --- |
| Release | [v0.7.0-chromaos-liuqin](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.0-chromaos-liuqin) |
| 镜像 | `fydeos.img.gz` 1,646,951,021 B（20 GiB 稀疏盘，loopback） |
| ESP | `esp.tar.zst`：loader.conf + Image 55,302,656 B + initrd 258,457 B + dtb 134,067 B |
| 固件 | `firmware.tar.zst` 27,539,360 B（白名单：GPU/DSP/WCN6855/BT/触控/法规库） |
| 模块 | `modules.tar.zst` 4.7 MiB（kit 7.3.6，531 个 .ko） |
| 用户态 | FydeOS v23.1 Preview1 VMware ARM64（官方 vmdk） |
| 启动方式 | systemd-boot → `chroma.partlabel=win_data`、`chroma.img=/chroma-liuqin/fydeos.img`、`chroma.rootpart=3` |

关键约束：FydeOS 的 ROOT-A 只有 2.59 GiB，实测余量 560 MiB —— 固件必须按白名单
打包，整池 912 MiB 会 ENOSPC。

**还没上机。** 上机前要先确认平板上的 ESP 与 `win_data` 分区位置。
