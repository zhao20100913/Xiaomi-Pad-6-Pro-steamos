# 小米平板 6 Pro 刷 FydeOS（ChromaOS）—— 通用刷入手册

> 设备：Xiaomi Pad 6 Pro（liuqin，SM8475）
> **不依赖平板当前装了什么系统**：不管现在是 Zaviya、Debian、原厂 Android，
> 还是系统根本起不来，全部流程都走 Bootloader + Recovery + ADB。
> 前提：Bootloader 已解锁（这台机器之前刷过，已解锁）
> 性质：首次上机验证，全程可回滚

---

## 0. 硬性规则

1. 每个 Phase 结束**停下汇报**，Phase 0 的输出原样贴回。
2. 前提不满足（分区不存在、空间不够、sha256 不符）**立刻停**。
3. 只写两处：**宿主分区里的镜像文件** + **`boot_a`**。不碰其它分区。
4. 刷 `boot_a` 前必须先备份。
5. 不要 `fastboot erase` / `format` 任何分区。

---

## 1. 原理

ABL 只认 `boot_a` 的 Android boot 镜像。我们刷一份"kit 内核 + ChromaOS initramfs"的
`boot.img`，它启动后按 cmdline 去挂载某个 GPT 分区、循环挂载里面的磁盘镜像、
切到镜像里的第 3 个分区（ROOT-A）。

cmdline 里的关键字段（**分区名是写死的**）：

```
chroma.partlabel=<宿主分区 GPT 名>
chroma.img=/chroma-liuqin/fydeos.img
chroma.rootpart=3
```

所以只需要：**一张 20 GiB 的镜像文件放在宿主分区里** + **换掉 boot_a**。

---

## 2. 需要的东西

### 2.1 镜像（二选一，按你的宿主分区名）

**A. 宿主分区叫 `linux_home`**（当前这台平板就是）：
<https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.3-chromaos-liuqin>

| 文件 | 大小 | sha256 |
| --- | --- | --- |
| `chroma-boot.img` | 20,914,176 | `9d046fc788f58b469cab42c13a25d418e4b9cb878de59afa089977582a1f8301` |
| `fydeos.img.gz` | 1,669,004,397 | `0908b4fe43e0a88e697531063aed7d0c1aae9a03a4c91cac886a5a01ef8cd227` |

（v0.7.3 在 v0.7.2 基础上补了设备 ALSA UCM 和 early_modules。）

**B. 宿主分区叫 `chroma`**：
<https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.1-chromaos-liuqin>

| 文件 | 大小 | sha256 |
| --- | --- | --- |
| `chroma-boot.img` | 20,914,176 | `2dd7c87f91674dd9446ad14b25edfbf24f03282a036850f733897b8e8ca41e77` |
| `fydeos.img.gz` | 1,666,136,254 | `8af5cf34adb9375731284683afd7da8639207f0f18bfced502301525a2062e8b` |

**如果两个分区都没有**：见 §7。

### 2.2 工具

- **fastboot 30.0.5**（`pt-r30`；platform-tools 37 刷大镜像会 `std::bad_alloc`）
- `adb`
- Recovery 镜像 `installer.img`（65,871,872 B，sha256
  `8ad8ac2b5ecbcb3252a4ca6e9050ca2dc7242b52caa44e28719c3fe8aec5b625`）：
  <https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.9-zaviya-wifi>
- `blkro.py`（解锁 UFS 只读封存，之前用过的那个）

下载后校验：`certutil -hashfile <文件> SHA256`，对不上就停。

---

## 3. Phase 0：进 Bootloader → Recovery（不看当前系统）

### 3.1 进 Bootloader

任选能成功的一种：

- **按住 音量下 + 电源** 直到出现 fastboot 界面；
- 系统还能连 ADB：`adb reboot bootloader`；
- 屏幕黑屏/死机：长按电源 10 秒强制关机，再按住 音量下 + 电源。

```powershell
fastboot devices        # 应有序列号
```

### 3.2 临时启动 Recovery

```powershell
fastboot boot installer.img
```

等 10–20 秒，然后：

```powershell
adb devices             # 看不到就拔插一次 USB-C（Recovery 只在一种方向枚举）
```

### 3.3 读分区（输出必须贴回）

```powershell
adb shell "ls -l /dev/disk/by-partlabel"
adb shell "cat /proc/partitions"
adb shell "ls /usr/bin/gzip /usr/bin/gunzip /usr/bin/tar /usr/sbin/mkfs.ext4 2>&1"
```

判定：

| 条件 | 用哪套镜像 | 宿主分区 |
| --- | --- | --- |
| 有 `linux_home` | A（v0.7.2） | linux_home |
| 有 `chroma` | B（v0.7.1） | chroma |
| 都没有 | 停，汇报（见 §7） | — |

记下宿主分区的设备节点（例如 `/dev/sda37`）。

---

## 4. Phase 1：把镜像写进宿主分区

下面用 `$DEV` 代表宿主分区节点、`$PART` 代表 GPT 名（如 `linux_home`）。

### 4.1 解锁并挂载

```powershell
adb push blkro.py /run/blkro.py
adb shell "/usr/bin/python3 -I -B /run/blkro.py rw /dev/sda $DEV"
adb shell "mkdir -p /mnt/host && mount -t ext4 $DEV /mnt/host"
adb shell "df -h /mnt/host"
```

可用空间必须 **≥ 22 GiB**。不够就停，汇报。

### 4.2 推镜像并解压

```powershell
adb push fydeos.img.gz /mnt/host/fydeos.img.gz
adb shell "mkdir -p /mnt/host/chroma-liuqin && /usr/bin/gzip -dc /mnt/host/fydeos.img.gz > /mnt/host/chroma-liuqin/fydeos.img && rm -f /mnt/host/fydeos.img.gz && sync"
adb shell "ls -l /mnt/host/chroma-liuqin/fydeos.img"
```

大小必须是 **21474836480** 字节。

> 如果 Recovery 里没有 `/usr/bin/gzip`：在 PC 上解压再流式写入（慢但可行，约 20 分钟）
> ```powershell
> adb shell "mkdir -p /mnt/host/chroma-liuqin"
> cmd /c "gzip -dc fydeos.img.gz | adb shell 'cat > /mnt/host/chroma-liuqin/fydeos.img'"
> ```

### 4.3 收尾

```powershell
adb shell "sync; umount /mnt/host"
adb shell "/usr/bin/python3 -I -B /run/blkro.py ro /dev/sda $DEV"
```

---

## 5. Phase 2：备份 boot_a，刷 boot.img

### 5.1 备份（必做）

```powershell
adb shell "dd if=/dev/disk/by-partlabel/boot_a of=/run/boot_a.bak bs=4M"
adb pull /run/boot_a.bak
adb shell "sha256sum /run/boot_a.bak"
```

`boot_a.bak` 留在 PC 上，不要删。

### 5.2 刷入

```powershell
adb shell "/usr/sbin/liuqin-reboot bootloader"
fastboot devices
fastboot flash boot_a chroma-boot.img
fastboot --set-active=a
fastboot reboot
```

---

## 6. Phase 3：看启动

屏幕会滚内核与 ChromaOS init 的日志（cmdline 带 `console=tty0 loglevel=7`）：

| 屏幕出现 | 含义 |
| --- | --- |
| `Found host partition (linux_home)` / `(chroma)` | 宿主分区找到了 |
| `Attaching loopback image: …/chroma-liuqin/fydeos.img` | 镜像定位对了 |
| `Mounted rootfs … switching root` | 切根成功 |
| `Timed out waiting for host partition` | 分区名和 cmdline 不一致 |
| `Could not locate disk image` | 镜像路径/文件不对 |
| 一直小米 logo / 重启循环 | ABL 不接受这个 boot.img |

不管结果如何，**拍照发回**。

---

## 7. 两个分区都没有时

平板上的分区名是构建 `chroma-boot.img` 时写死的，不能随手用别的名字。可选：

1. **新建一个 GPT 名为 `chroma` 的 ext4 分区**（≥ 24 GiB）——之后用 §2.1 的 A 或 B 套件；
   需要设备上有空闲 GPT 空间和分区工具（当前 Recovery 可能没有 `sgdisk`，可以先确认）。
2. **用现有的某个 ≥22 GiB 的 ext4 分区**——把它的 GPT 名发回来，
   重新出一次 `chroma-boot.img`（约 10 分钟），流程与 §4–§6 完全一样。

---

## 8. 回滚（任何阶段）

能进 bootloader：

```powershell
fastboot flash boot_a boot_a.bak
fastboot reboot
```

进不去 fastboot 就用 Recovery：

```powershell
fastboot boot installer.img
adb shell "dd if=/run/boot_a.bak of=/dev/disk/by-partlabel/boot_a bs=4M"
adb shell "sync"
```

> 宿主分区里的 `fydeos.img` 不影响原系统，想腾空间删 `/chroma-liuqin/` 即可。

---

## 9. 备注

- 这套流程对**原厂 Android / Zaviya / Debian / 无系统**都适用——不依赖系统里的任何程序。
- `esp.tar.zst` 是 UEFI 路线用的；同一 Release 里附了 `liuqin-uefi.7z`（Mu-Silicium UEFI，
  密码 `liuqin-uefi-local`，内含 `Mu-liuqin.img`）。UEFI 路线：`fastboot boot Mu-liuqin.img`
  → 从 ESP 的 systemd-boot 启动。ABL 路线（本手册）不需要它。
- 镜像本身还没有实机启动过；CI 的 `TASK=verify` 全过（GPT CRC、e2fsck、模块/固件/补丁）。
- 之前踩过的坑照旧适用：fastboot 必须 30.0.5、Recovery ADB 要拔插方向、UFS 不解锁会
  `Operation not permitted`、ABL 不认 misc 里的 BCB（回 fastboot 只能按键组合）。
