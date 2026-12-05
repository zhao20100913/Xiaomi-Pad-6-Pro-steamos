# 安装（两步）

> 前提：平板已解锁，且已用上游 v0.6.0 装好 Ubuntu 双系统并能启动（分区名
> `linux_root` / `linux_home`）。全程需要 PC（adb + fastboot）。
> 只写 `boot_a` 与那块大分区；Android、`boot_b` 不动，可回滚。

## 0. 下载

从 [Release v0.2.0-kit](https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.2.0-kit) 取：

```
boot-steamos-kit.img
boot-steamos-kit.img.sha256
steamos-liuqin-rootfs.tar.gz.part-00.part … -02.part
steamos-liuqin-rootfs.tar.gz.sha256
parts.sha256
```

校验：`sha256sum -c boot-steamos-kit.img.sha256`（分卷用 `sha256sum -c parts.sha256`，清单里是相对文件名）。

## 1. 平板 Ubuntu 里换根

把 `device/stage-steamos.sh` 拷进平板（或在平板上 `curl` 下来）：

```bash
sudo bash stage-steamos.sh https://github.com/<you>/<repo>/releases/download/<tag>
# 产物只在 Actions artifact 里时，先把整个目录传到平板再：
#   sudo BASE_URL=file:///path/to/dir bash stage-steamos.sh
```

脚本会：校验两个分区 → 格式化 `linux_home`（原 Ubuntu `/home`，**会被清空**）为 ext4 →
解包 SteamOS → 互换 `linux_root` / `linux_home` 分区名。看完输出**先别重启**。

回滚：`sudo bash stage-steamos.sh --rollback`（换回分区名；SteamOS 已写入的数据不恢复）。

## 2. PC 刷 boot

```bash
adb reboot bootloader
fastboot flash boot_a boot-steamos-kit.img
fastboot reboot
```

> 只刷 `boot_a`。要回 Ubuntu：刷回上游 v0.6.0 的 `boot.img` 并 `--rollback`。

## 3. 首启（默认 `debug_boot=1`）

首启停在 `multi-user.target`：屏幕上是 TTY（显示栈没起来时可能黑屏，不影响 SSH）。

- 账号：`steamos` / `steamos`（登录后立刻改）
- 网络：`nmcli device wifi connect <SSID> password <pw>`
- 串口/USB：`ip a` 看是否拿到地址

按顺序验证，一次一项：

```bash
uname -a                                  # 7.3.6-…liuqin…
ls /lib/modules/; ls /lib/firmware/qcom/sm8475/liuqin/ | head
dmesg | grep -iE 'adreno|panel|novatek|wcn6855|wcd938x' | head -30
ip a; ping -c1 1.1.1.1
systemctl --failed
```

## 4. 进桌面 / 游戏模式

```bash
sudo systemctl set-default graphical.target
sudo systemctl start sddm            # 或 start-gamescope-session（Frame 的会话入口）
```

Frame 的 `start-gamescope-session gamescope-session.target` 在 liuqin 的 Adreno 上是否能起
gamescope，尚未验证；先确认 TTY、网络、DRM（`/dev/dri/card0`）与 Vulkan
（`vulkaninfo --summary` 里应出现 freedreno）再试。

## 风险

- 格式化 `linux_home` 会清掉 Ubuntu 的 `/home`，先备份。
- 首次进桌面黑屏时不要反复刷机：先看 `dmesg`/`journalctl -b`，再用 TTY 修。
- x86 游戏：Frame 镜像没有 FEX/box64/Proton，Steam 库里的 x86 游戏暂时跑不了。
