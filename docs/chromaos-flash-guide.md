# 小米平板 6 Pro（liuqin）刷 FydeOS/ChromaOS —— 操作手册（给执行方 AI）

> 设备：Xiaomi Pad 6 Pro，代号 liuqin，SoC SM8475（骁龙 8+ Gen 1）
> 当前系统：liuqin-linux-kit 的 **Debian 14**（kit 的 ABL 多系统方案，默认系统镜像在 `boot_a`）
> 目标：把默认引导换成 ChromaOS/FydeOS 的 **B 路线**（ABL 直接启动，不依赖 UEFI）
> 性质：**第一次上机验证**，所有步骤都要能回滚

---

## 0. 给执行方的硬性规则

1. **每个阶段结束就停下汇报**，不要一次跑完。尤其是 `Phase 0` 的输出必须原样贴回。
2. 任何一步的前提不满足（找不到设备/分区、空间不够、sha256 不符），**立刻停**，不要"顺手试一下"。
3. 只在两个地方写盘：新建的 `chroma` 分区、`boot_a`。**不要**碰 `userdata`、`super`、`linux_boot`、
   `persist`、`metadata`。
4. 每次写盘前先做备份（`Phase 3` 有命令）。
5. 不要 `fastboot flash` 未经确认的镜像，不要 `fastboot erase`/`format` 任何东西。

---

## 1. 原理（一句话）

平板 ABL 只认 `boot_a` 里的 Android boot 镜像。我们准备一份"kit 内核 + ChromaOS initramfs"的
`boot.img`，它启动后按 cmdline 里的
`chroma.partlabel=chroma` → `chroma.img=/chroma-liuqin/fydeos.img` → `chroma.rootpart=3`
去循环挂载一个 20 GiB 的磁盘镜像，那个镜像里就是 FydeOS。

所以**只需要两样东西**：一个新的 ext4 分区（放镜像）、一个替换 `boot_a` 的 `boot.img`。

---

## 2. 要用的文件（在 PC 上下载）

Release 地址（公开）：

```
https://github.com/zhao20100913/Xiaomi-Pad-6-Pro-steamos/releases/tag/v0.7.0-chromaos-liuqin
```

必下两个资产：

| 文件 | 大小 | sha256 |
| --- | --- | --- |
| `chroma-boot.img` | 20,078,592 B | `afc227666d8924c528e70024c2f61a12dfb0b585c0994f75c4a50a71bd8e5215` |
| `fydeos.img.gz` | 约 1.65 GB | `568281cad48884c1f50eb48c2c476318f758c03d9181bd5151692cb8eb00c6e4` |

下载后必须校验：

```bash
sha256sum chroma-boot.img fydeos.img.gz
```

两个值对不上就停。

> `chroma-boot.img` 里 baked 的是 `chroma.partlabel=chroma`，所以下面**必须**建一个 GPT 名为
> `chroma` 的分区。若空间不够只能放进现有分区，见 §7 的 B 方案（需要重新构建一次 boot.img）。

---

## 3. Phase 0：侦察（只读，不改任何东西）

### 3.1 连上平板

平板现在跑 Debian，推荐 **SSH**（PC 与平板同一 WiFi）：

```bash
# 平板上（本地终端）：
hostname -I            # 记下 IP
systemctl status ssh   # 不是 active 就先 sudo systemctl enable --now ssh

# PC 上：
ssh <用户名>@<平板IP>
```

SSH 连不上时的备选：
- 用 USB 键盘 + 平板屏幕直接在平板的终端里操作（下面所有 `sudo` 命令都能本地跑）；
- 需要把文件从 PC 拷过去时，用 U 盘（exFAT）或 `scp`。

### 3.2 采集事实（把这些输出原样发给用户）

```bash
cat /etc/os-release | head -3
uname -r
findmnt -no SOURCE,TARGET /

# 磁盘与分区（UFS 一般显示为 /dev/sdX）
lsblk -o NAME,SIZE,FSTYPE,LABEL,PARTLABEL,MOUNTPOINTS
ls -l /dev/disk/by-partlabel/

# 那块盘还剩多少 GPT 空闲空间
DISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
echo "DISK=$DISK"
sudo sgdisk -p "/dev/$DISK"          # 看 Last usable sector 与现有分区
sudo parted -s "/dev/$DISK" unit GiB print free

# 现有根分区还剩多少空间（B 方案用）
df -h /

# 工具是否齐
for c in sgdisk partprobe parted mkfs.ext4 gunzip curl; do command -v $c || echo "缺 $c"; done

# 确认 boot_a 存在、多大
sudo blockdev --getsize64 /dev/disk/by-partlabel/boot_a 2>/dev/null
sudo cat /proc/cmdline
```

### 3.3 判定

| 条件 | 走哪条路 |
| --- | --- |
| `parted print free` 里有一段 **≥ 24 GiB** 的空闲 | **A 方案**（§4 起，完全自足） |
| 没有 24 GiB 空闲，但根分区 `df` 剩余 **≥ 22 GiB** | **B 方案**（§7，需要重出一份 `boot.img`） |
| 两者都不满足 | 停，汇报。需要先腾空间或做一份更小的镜像 |

把判定结果和 3.2 的输出一起汇报，再进下一阶段。

---

## 4. Phase 1（A 方案）：建 `chroma` 分区

```bash
DISK=$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")
sudo sgdisk -n 0:0:+24G -t 0:8300 -c 0:chroma "/dev/$DISK"
sudo partprobe "/dev/$DISK" || sudo udevadm settle
ls -l /dev/disk/by-partlabel/chroma
```

`-t 0:8300` = Linux filesystem 类型，`-c 0:chroma` = GPT 名 `chroma`（**必须叫这个**）。

注意：如果 `partprobe` 报设备忙或 `by-partlabel/chroma` 没出现，**不要继续**。
先 `sudo reboot` 一次，重启后再确认设备节点，然后从 Phase 2 继续（分区已经建好了）。

格式化并挂上：

```bash
sudo mkfs.ext4 -L chroma -m 0 /dev/disk/by-partlabel/chroma
sudo mkdir -p /mnt/chroma
sudo mount /dev/disk/by-partlabel/chroma /mnt/chroma
df -h /mnt/chroma
```

`df` 里要能看到 ~24 GiB、可用 ≥ 20 GiB。

---

## 5. Phase 2：把镜像放进去

镜像从 PC 拷到平板（或平板上直接 `curl`，约 1.65 GB）：

```bash
# PC → 平板
scp fydeos.img.gz <用户名>@<平板IP>:/tmp/fydeos.img.gz

# 平板
sha256sum /tmp/fydeos.img.gz     # 必须等于 568281ca…
```

解压到分区里（这一步会实写 20 GiB，需要几分钟）：

```bash
sudo mkdir -p /mnt/chroma/chroma-liuqin
sudo sh -c 'gunzip -c /tmp/fydeos.img.gz > /mnt/chroma/chroma-liuqin/fydeos.img'
sudo sync
sudo ls -lh /mnt/chroma/chroma-liuqin/fydeos.img     # 必须是 21474836480 字节
sudo df -h /mnt/chroma
sudo umount /mnt/chroma
```

> 镜像内部是固定 20 GiB（21474836480 B），分区 24 GiB 够用。
> 如果 `df` 显示可用空间 < 21 GiB，说明分区建小了，回 Phase 1 重建。

---

## 6. Phase 3：备份 `boot_a` 并换引导

### 6.1 备份（必做）

```bash
sudo dd if=/dev/disk/by-partlabel/boot_a of=/root/boot_a.debian14.img bs=4M status=progress
sudo sha256sum /root/boot_a.debian14.img | tee /root/boot_a.debian14.sha256
sudo sgdisk --backup=/root/gpt.backup.bin "/dev/$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")"
```

把 `boot_a.debian14.img` 拷到 PC 留一份：`scp <用户名>@<平板IP>:/root/boot_a.debian14.img .`

### 6.2 刷入

```bash
scp chroma-boot.img <用户名>@<平板IP>:/tmp/chroma-boot.img
# 平板
sha256sum /tmp/chroma-boot.img    # 必须等于 afc22766…
sudo dd if=/tmp/chroma-boot.img of=/dev/disk/by-partlabel/boot_a bs=4M conv=fsync status=progress
sudo sync
N=$(stat -c %s /tmp/chroma-boot.img)
sudo dd if=/dev/disk/by-partlabel/boot_a of=/tmp/readback.img bs=4M count=$(( (N+4194303)/4194304 )) status=none
cmp -n "$N" /tmp/chroma-boot.img /tmp/readback.img && echo "回读 OK"
```

`cmp` 不相等就停，说明写入有问题。

### 6.3 重启

```bash
sudo reboot
```

---

## 7. Phase 4：看启动日志

屏幕会直接滚内核和 ChromaOS init 的日志（cmdline 里有 `console=tty0 loglevel=7`）。

| 屏幕最后停在 | 含义 | 处理 |
| --- | --- | --- |
| 一直小米 logo / 直接重启 | ABL 不接受这个 boot.img | 回滚（§9），汇报 |
| `Found host partition (chroma)` | 分区找对了 | 继续看下一行 |
| `Timed out waiting for host partition (partlabel=chroma)` | 分区名不是 `chroma` | 见 §8 的 B 方案（按真实分区名重出 boot.img） |
| `Could not locate disk image on …` | 镜像没放对位置 | 检查 `<分区根>/chroma-liuqin/fydeos.img` |
| `Attaching loopback image` 后挂载失败 | 镜像不完整/分区空间不足 | 重新解压镜像 |
| `Mounted rootfs … switching root` | 成功 | 等 FydeOS 起来 |

没有串口，取不到日志时：插 USB 键盘，`Alt`+`F1/F2` 切换控制台，或用重启后的 `journalctl`（如果系统起来了）。

---

## 8. B 方案：没有 24 GiB 空闲空间时

思路：镜像放在**现有根分区**里（Debian 的 `/chroma-liuqin/fydeos.img`），代价是要把
`chroma.partlabel` 改成那个分区的真实 GPT 名（形如 `lqr_ab12cd34ef56`）。

1. `Phase 0` 里拿到根分区的 PARTLABEL，例如 `lqr_ab12cd34ef56`；
2. 把这个名字交给仓库重新构建一次 `chroma-boot.img`（工作流输入 `partlabel=<那个名字>`）。
   发布出来的 `chroma-boot.img` 里 cmdline 会带上正确的名字；
3. 然后照 §5（但目标改成 `sudo mkdir -p /chroma-liuqin`，写到根分区）和 §6 执行。

镜像要 20 GiB，根分区剩余必须 ≥ 22 GiB，否则先清理。

---

## 9. 回滚（任意阶段出问题都用这个）

**两种情况，命令不同。刷之前先把 `boot_a.debian14.img` 拷到 PC，否则平板起不来时没法就地回滚。**

### 9.1 平板还能起来（当前还是 Debian）

```bash
sudo dd if=/root/boot_a.debian14.img of=/dev/disk/by-partlabel/boot_a bs=4M conv=fsync
sudo sync && sudo reboot
```

### 9.2 平板起不来（刷完 boot_a 后黑屏/重启循环）

平板上用电源键 + 音量下进 Bootloader（Fastboot），从 PC：

```bash
fastboot devices
fastboot flash boot_a boot_a.debian14.img
fastboot reboot
```

fastboot 不认分区名时先 `fastboot getvar all 2>&1 | grep -i boot` 确认 A 槽名字。

`boot_a.debian14.img` 就是刷之前的 Debian 引导，写回去就回到 Debian 14。
GPT 没动过的话不需要恢复 `gpt.backup.bin`；动过的话：

```bash
sudo sgdisk --load-backup=/root/gpt.backup.bin "/dev/$(lsblk -no PKNAME "$(findmnt -no SOURCE /)")"
```

> 注意：kit 的 `linux_boot` 里还登记着 Debian 是默认系统，但 ABL 实际只看 `boot_a`。
> 所以回滚 = 把 `boot_a` 写回去，不用碰 `linux_boot`。

---

## 10. 已知风险（执行前请让用户知情）

1. **一次都没在真机上验证过**：这份 `boot.img` 是 CI 用 kit 内核 + ChromaOS initramfs 现拼的。
2. ChromaOS 镜像本身也没上过机（FydeOS v23.1 VMware ARM64 + liuqin 设备包）。
3. 显示依赖 kit 内核的面板 quirk 参数（已写进 cmdline），但没验证过 FydeOS 起来后屏幕是否正常。
4. Wi-Fi 用的 WCN6855 固件已打进镜像，但原厂 `bd_m81.elf` 没取，可能需要再补。
5. 刷 `boot_a` 后 Debian 暂时起不来（镜像还在，回滚即可）。

## 11. 汇报模板（每个阶段结束用）

```
阶段：Phase N
命令：<执行了什么>
结果：<关键输出>
判定：继续 / 停止（原因）
下一步：<准备做什么>
```
