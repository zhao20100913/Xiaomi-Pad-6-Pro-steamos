# 任务：给 Xiaomi Pad 6 Pro 刷入 ChromaOS/FydeOS（v0.7.4）

> 你是**执行者**：在插着 USB 的 PC 上按步骤操作。每一步都有「预期」和「失败就停」。
> 不要跳步，不要自由发挥，不要执行本文以外的擦除/格式化命令。

---

## 0. 最终要到达的状态（验收）

- `boot_a` = `chroma-boot.img`（本地有备份 `boot_a.bak`）
- `linux_home` 分区里有 `/chroma-liuqin/fydeos.img`（20 GiB）
- 重启后屏幕出现 ChromaOS 的启动日志

---

## 1. 常量（照抄，不要改）

发布页：<https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.4-chromaos-liuqin>

| 要下载的文件 | 大小 | sha256 |
| --- | --- | --- |
| `chroma-boot.img` | 20914176 | `138a040f6d972831279be42642fe5e2cd7c42f13a7ab5a0412e5a3660b3dbc8a` |
| `fydeos.img.gz` | 1650265817 | `20999030120908f464573f1a051b8a3ed949e9f056eaeedcaa5c1fb3d73b92ac` |

还需要（同一个仓库，别的 release）：

- `installer.img`（65,871,872 B，sha256 `8ad8ac2b5ecbcb3252a4ca6e9050ca2dc7242b52caa44e28719c3fe8aec5b625`）
  → <https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.9-zaviya-wifi>
- `blkro.py`（之前用过的 UFS 解锁脚本）

设备常量：

```
宿主分区 GPT 名   : linux_home
宿主分区在 v0.7.4 里的设备名 : 现场查（通常是 /dev/sda37，以 ls 结果为准）
镜像路径          : /chroma-liuqin/fydeos.img（相对 linux_home 根）
镜像大小（字节）  : 21474836480
```

工具：**fastboot 30.0.5**（platform-tools 37 会 `std::bad_alloc`，不要用）、`adb`。

---

## 2. Preflight（只读，不改）

```powershell
fastboot --version          # 必须看到 30.0.5
adb version
certutil -hashfile chroma-boot.img SHA256
certutil -hashfile fydeos.img.gz SHA256
certutil -hashfile installer.img SHA256
```

**预期**：三个 sha256 与上表一致。
**不一致 → 停，回报「校验失败」并附实际值。**

---

## 3. Phase A：进 Bootloader

任选一种（直到 `fastboot devices` 有输出）：

1. 平板还能连 adb：`adb reboot bootloader`
2. 关机后 **音量下 + 电源** 按住
3. 黑屏/卡死：长按电源 10 秒强制关机，再 **音量下 + 电源**

```powershell
fastboot devices
```

**预期**：一行 `<序列号> fastboot`。
**没有输出 → 停，回报「进不去 bootloader」**（附上屏幕照片/现象）。

---

## 4. Phase B：临时启动 Recovery

```powershell
fastboot boot installer.img
```

等 10–20 秒，然后：

```powershell
adb devices
```

**预期**：出现一个 device。
**看不到 → 拔插一次 USB-C（换个方向插），再试 `adb devices`；仍看不到 → 停，回报。**

---

## 5. Phase C：确认分区（只读）

```powershell
adb shell "ls -l /dev/disk/by-partlabel"
adb shell "cat /proc/partitions"
```

**注意：Recovery 的 `/dev/disk/by-partlabel` 里通常没有 `linux_home`**（kit 的 Recovery 只给
boot_a / boot_b / persist / userdata 建别名）。这不代表分区不存在。用内核 uevent 判断：

```powershell
adb shell "for p in /sys/class/block/sda*/uevent; do grep -q 'PARTNAME=linux_home' $p && echo $p; done"
```

**预期**：输出一行 `/sys/class/block/sda37/uevent`（或别的 sda 编号）→ 记下 `sda37`，
后续 `$DEV = /dev/sda37`。

**如果没有任何输出 → 停，回报**（把这一步的输出和 `cat /proc/partitions` 贴回来）。
**不要**改用其它分区名——boot.img 里的 `chroma.partlabel=linux_home` 是写死的。

---

## 6. Phase D：解锁、挂载、查空间

> `blkro.py` 若本地没有，按下面内容新建（保存为 `blkro.py`）：
>
> ```python
> #!/usr/bin/python3
> import fcntl, os, struct, sys
> BLKROSET = 0x125d
> def set_ro(dev, ro):
>     fd = os.open(dev, os.O_RDONLY)
>     try: fcntl.ioctl(fd, BLKROSET, struct.pack('i', 1 if ro else 0))
>     finally: os.close(fd)
> if len(sys.argv) < 3 or sys.argv[1] not in ('rw','ro'):
>     print('usage: blkro.py rw|ro <dev> [...]', file=sys.stderr); sys.exit(2)
> ro = sys.argv[1] == 'ro'
> for dev in sys.argv[2:]:
>     set_ro(dev, ro); print('ok', 'ro' if ro else 'rw', dev)
> ```

```powershell
adb push blkro.py /run/blkro.py
adb shell "/usr/bin/python3 -I -B /run/blkro.py rw /dev/sda $DEV"
adb shell "mkdir -p /mnt/host && mount -t ext4 $DEV /mnt/host"
adb shell "df -h /mnt/host"
```

把 `$DEV` 换成 Phase C 查到的设备节点。

**预期**：挂载成功，可用空间 **≥ 22 GiB**。
**挂不上或空间不够 → 停，回报 `df` 输出。**

---

## 7. Phase E：写入镜像

```powershell
adb push fydeos.img.gz /mnt/host/fydeos.img.gz
adb shell "mkdir -p /mnt/host/chroma-liuqin && /usr/bin/gzip -dc /mnt/host/fydeos.img.gz > /mnt/host/chroma-liuqin/fydeos.img && rm -f /mnt/host/fydeos.img.gz && sync"
adb shell "stat -c %s /mnt/host/chroma-liuqin/fydeos.img"
```

**预期**：最后一条输出 `21474836480`。
**不是 → 停，回报实际值。**

收尾：

```powershell
adb shell "sync; umount /mnt/host"
adb shell "/usr/bin/python3 -I -B /run/blkro.py ro /dev/sda $DEV"
```

---

## 8. Phase F：备份 boot_a（必须做）

```powershell
adb shell "dd if=/dev/disk/by-partlabel/boot_a of=/run/boot_a.bak bs=4M"
adb pull /run/boot_a.bak
adb shell "sha256sum /run/boot_a.bak"
```

**预期**：`adb pull` 成功，记下 `boot_a.bak` 的 sha256。
**备份失败 → 停，不要刷 boot_a。**

---

## 9. Phase G：刷入并重启

```powershell
adb shell "/usr/sbin/liuqin-reboot bootloader"
fastboot devices
fastboot flash boot_a chroma-boot.img
fastboot --set-active=a
fastboot reboot
```

> 如果 `/usr/sbin/liuqin-reboot` 不存在，可以改用 `adb reboot bootloader`（是否能工作取决于当前
> Recovery）；再不行就长按 音量下 + 电源 进 bootloader，然后从 `fastboot flash` 那行继续。

**预期**：`fastboot flash` 显示 OKAY；`--set-active=a` 成功。

---

## 10. Phase H：检查启动（拍照）

屏幕会滚内核和 ChromaOS init 日志（cmdline 带 `console=tty0 loglevel=7`）。

| 屏幕上出现 | 结论 |
| --- | --- |
| `Found host partition (linux_home)` | 分区对 |
| `Attaching loopback image: …/chroma-liuqin/fydeos.img` | 镜像路径对 |
| `Mounted rootfs … switching root` | 切根成功 |
| `Timed out waiting for host partition` | 分区名不对（回报） |
| `Could not locate disk image` | 镜像位置不对（回报） |
| 一直小米 logo / 重启循环 | ABL 不接受 boot.img（回滚） |

**不管结果如何，拍照发回。**

---

## 11. 回滚（任何阶段出问题）

能进 bootloader：

```powershell
fastboot flash boot_a boot_a.bak
fastboot reboot
```

---

## 12. 你要交回的报告（固定格式）

```
RESULT: <成功 / 失败在第几阶段>
DEV: <linux_home 的设备节点>
BOOT_A_SHA: <boot_a.bak 的 sha256>
SCREEN: <Phase H 看到的关键字，或「没起来」>
NOTES: <任何和预期不符的地方>
```

---

## 13. 绝对不要做

- 不 `fastboot erase` / `format` / `format` 任何分区
- 不碰 `linux_root`、`linux_boot`、`userdata`、`super`、`persist`、`metadata`、`boot_b`
- 不把 `chroma-boot.img` 刷到 `boot_b`
- `linux_home` 里除了 `/chroma-liuqin/` 之外不要动别的文件

---

## 附：这个镜像是什么

- 版本 `v0.7.4-chromaos-liuqin`：FydeOS/ChromaOS loopback 镜像 + **方案 B 内核包**
  （`v0.2.4-chromaos-kernel-736`，7.3.6 内核树 + kit 的 100 个 liuqin 补丁，按
  linux-chromaos 的 `package-chroma.sh` 打包：Image 63,248,896 / dtb 134,067 / modules 6,215,175）
- boot.img 里 cmdline：`chroma.partlabel=linux_home  chroma.img=/chroma-liuqin/fydeos.img  chroma.rootpart=3`
- **从未在真机启动过**；这次就是首次上机。
