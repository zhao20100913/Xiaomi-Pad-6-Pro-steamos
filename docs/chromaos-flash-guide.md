# 小米平板 6 Pro 刷 FydeOS（ChromaOS）—— 执行手册（给 PC 上的 AI）

> 设备：Xiaomi Pad 6 Pro（liuqin，SM8475）
> 当前系统：Zaviya（SteamOS/Arch），`linux_root` = /dev/sda36，`linux_home` = /dev/sda37（452 GiB）
> 目标：刷 ChromaOS/FydeOS **ABL 路线**（不需要 UEFI 固件）
> 性质：**首次上机验证**，全程可回滚
> 版本：**v0.7.2-chromaos-liuqin**

---

## 0. 硬性规则

1. 每个 Phase 结束**停下汇报**，`Phase 0` 的输出必须原样贴回。
2. 任何前提不满足（分区不存在、空间不够、sha256 不符）**立刻停**，不要"顺手试"。
3. 只写两处：`linux_home` 分区里的镜像文件、`boot_a`。**不要动** `linux_root`、`linux_boot`、
   `userdata`、`super`、`persist`、`metadata`、`boot_b`。
4. 刷 `boot_a` 前必须先备份。
5. 不要 `fastboot erase`/`format` 任何分区。

---

## 1. 原理（一句话）

ABL 只认 `boot_a` 里的 Android boot 镜像。我们换上一份"kit 内核 + ChromaOS initramfs"的
`boot.img`，它启动后按 cmdline 里的

```
chroma.partlabel=linux_home  chroma.img=/chroma-liuqin/fydeos.img  chroma.rootpart=3
```

去挂载 `linux_home` 分区、循环挂载上面那个磁盘镜像、切到镜像里的第 3 个分区（ROOT-A）。
所以只需要两样：**一张 20 GiB 的镜像文件**（放进 `linux_home`）和**换掉的 `boot_a`**。

---

## 2. 要下载的文件

Release：<https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.2-chromaos-liuqin>

| 文件 | 大小 | sha256 |
| --- | --- | --- |
| `chroma-boot.img` | 20,914,176 | `e9798cb605dbfefcc208ab808e8e257de652bd5aab741c293aea079423a61deb` |
| `fydeos.img.gz` | 1,666,355,094 | `6fb299c817a4aaa27ed2919ad242cd6046d9ca99de57d68d28f3449a2bcc99f0` |

另外需要 Recovery 镜像（kit 的原生 Rec，用来在设备里操作分区）：

<https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.9-zaviya-wifi> →
`installer.img`（65,871,872 B，sha256 `8ad8ac2b5ecbcb3252a4ca6e9050ca2dc7242b52caa44e28719c3fe8aec5b625`）

PC 上还要有：**fastboot 30.0.5**（`pt-r30` 里的那个；platform-tools 37 刷大镜像会 `std::bad_alloc`）、
`adb`、以及之前用过的 `blkro.py`（UFS 只读封存解锁）。

下载后校验：

```powershell
certutil -hashfile chroma-boot.img SHA256
certutil -hashfile fydeos.img.gz SHA256
```

两个值对不上就停。

---

## 3. Phase 0：进 Recovery，读分区（只读）

```powershell
fastboot devices
fastboot boot installer.img
```

等 10–20 秒，然后：

```powershell
adb devices          # 看不到设备就拔插一次 USB-C（Recovery 只在一种方向枚举）
```

在设备 shell 里读（**这段输出必须贴回**）：

```powershell
adb shell "ls -l /dev/disk/by-partlabel"
adb shell "cat /proc/partitions"
adb shell "ls -l /dev/disk/by-partlabel/linux_home"
adb shell "ls /usr/bin/gzip /usr/bin/gunzip /usr/bin/tar /usr/sbin/mkfs.ext4 2>&1"
```

**判定**：

| 条件 | 走哪条 |
| --- | --- |
| `/dev/disk/by-partlabel/linux_home` 存在 | 继续 Phase 1（下面所有命令都按它） |
| 不存在，但有名字是 `chroma` 的分区 | 停，汇报（那是另一版 boot.img 用的目标） |
| 两者都没有 | 停，汇报 `ls /dev/disk/by-partlabel` 的全部内容——需要按真实分区名重出一份 boot.img |

---

## 4. Phase 1：把镜像写进 linux_home

**先解锁 UFS**（Recovery 默认只读封存，不解锁会报 `Operation not permitted`）：

```powershell
adb push blkro.py /run/blkro.py
adb shell "/usr/bin/python3 -I -B /run/blkro.py rw /dev/sda /dev/sda37"
adb shell "mkdir -p /mnt/lh && mount -t ext4 /dev/sda37 /mnt/lh"
adb shell "df -h /mnt/lh"
```

`df` 的可用空间必须 **≥ 22 GiB**（镜像解开后是 20 GiB）。

```powershell
adb push fydeos.img.gz /mnt/lh/fydeos.img.gz
```

设备内解压并校验（约 1–3 分钟）：

```powershell
adb shell "mkdir -p /mnt/lh/chroma-liuqin && /usr/bin/gzip -dc /mnt/lh/fydeos.img.gz > /mnt/lh/chroma-liuqin/fydeos.img && rm -f /mnt/lh/fydeos.img.gz && sync"
adb shell "ls -l /mnt/lh/chroma-liuqin/fydeos.img"
```

`ls` 显示的大小必须是 **21474836480** 字节。对不上就停。

收尾：

```powershell
adb shell "sync; umount /mnt/lh"
adb shell "/usr/bin/python3 -I -B /run/blkro.py ro /dev/sda /dev/sda37"
```

---

## 5. Phase 2：备份 boot_a，刷 chroma-boot.img

### 5.1 备份

```powershell
adb shell "dd if=/dev/disk/by-partlabel/boot_a of=/run/boot_a.bak bs=4M"
adb pull /run/boot_a.bak
adb shell "sha256sum /run/boot_a.bak"      # 记下这个值
```

把 `boot_a.bak` 留一份在 PC 上，**不要删**。

### 5.2 刷入

```powershell
adb shell "/usr/sbin/liuqin-reboot bootloader"
fastboot devices
fastboot flash boot_a chroma-boot.img
fastboot --set-active=a
fastboot reboot
```

`fastboot flash` 之后可以再 `fastboot getvar current-slot`（应为 a）。

---

## 6. Phase 3：看启动

屏幕会滚内核与 ChromaOS init 的日志（cmdline 带 `console=tty0 loglevel=7`）：

| 屏幕出现 | 含义 |
| --- | --- |
| `Found host partition (linux_home)` | 分区找对了 |
| `Attaching loopback image: /mnt/host/chroma-liuqin/fydeos.img` | 镜像定位对了 |
| `Mounted rootfs … switching root` | 切根成功 |
| `Timed out waiting for host partition (partlabel=linux_home)` | 分区名不对，停，汇报 |
| `Could not locate disk image on …` | 镜像没放对位置 |
| 一直小米 logo / 重启循环 | ABL 不接受 boot.img（先回滚） |

**每个结果都拍照发回**，不管是成功还是卡住。

---

## 7. 回滚（任何阶段出问题）

平板还能进 bootloader（音量下 + 电源）：

```powershell
fastboot flash boot_a boot_a.bak
fastboot reboot
```

回到 Zaviya。如果连 fastboot 都进不去，用 Recovery：

```powershell
fastboot boot installer.img
adb shell "dd if=/run/boot_a.bak of=/dev/disk/by-partlabel/boot_a bs=4M"
adb shell "sync"
```

> `linux_home` 里的 `fydeos.img` 不影响 Zaviya，不用删（想腾空间再删 `/mnt/lh/chroma-liuqin/`）。

---

## 8. 备注

- **当前平板的 `boot_a` 是 Zaviya 的启动镜像**，刷 ChromaOS 之前一定要按 5.1 备份。
- 这份教程用 `linux_home`（452 GiB）当宿主分区，**不需要重新分区**。
- `esp.tar.zst` 是给 UEFI 路线（Mu-Silicium + systemd-boot）用的，本次不用；想要的话另开一版。
- ChromaOS/FydeOS 镜像本身还没上过机，`TASK=verify` 已通过（GPT CRC、e2fsck、模块/固件/补丁全过）。
