# ChromaOS 上机：B 路线（ABL + kit 安装器当分区工具）

> 目标：不上 UEFI，用平板自己的 ABL 引导 ChromaOS。
> 依据：ChromaOS 的 `/init` 只从 `/proc/cmdline` 读 `chroma.*`（`ChromaOS/initramfs/init.c`），
> 谁把它启起来都行；`kit/make-dtb.sh` + `kit/pack-boot.py` 已经能给 liuqin 合成
> ABL 认的 boot.img（msm-id/board-id + `__symbols__` sink + `/chosen/bootargs`）。

## 先说清楚：kit 安装器不能直接装这份镜像

`installer/liuqin_gui/multiboot.py:37` 会校验 rootfs 里的**引导绑定模板**
（`etc/liuqin-native-root` 契约），只装一个磁盘镜像的 tar 会被直接拒绝；
`engine.py:34` 也把材料写死成 `installer.img / boot.img / rootfs.tar.gz`。

所以安装器在这条路线里只做三件它擅长的事：

1. 读真实 GPT、在空闲区新建分区（这一步是通用的）；
2. 生成/管理 `linux_boot`（ABL 的启动分区）；
3. 把你留在它的原生 Rec 里，Rec 带 ADB —— 我们靠这条通道往里塞文件。

## 步骤

### 1. 用安装器分一个区

```sh
uv run --project installer installer/install-gui.py
```

- 「设备与分区」：读取分区；
- **不要勾任何 Android / Linux 系统**（无系统也能进分区方案）；
- 新建一个 ext4 分区，容量 ≥ 镜像解压后大小（v0.7.0 是 20 GiB，建议直接给 24 GiB）；
- 确认方案 → 执行 → **留在 Rec，不要重启**。

### 2. 记下这个分区叫什么

```sh
adb shell 'ls -l /dev/disk/by-partlabel'
```

安装器建的分区通常是 `lqr_` + 12 位小写十六进制，比如 `lqr_ab12cd34ef56`。
**这个名字要原样填进下一步**，因为 ChromaOS 的 init 只按精确 GPT 名找宿分区
（自动探测名单只有 `win_data / Data / userdata / chroma / linux`）。

### 3. 按这个名字重出一份 boot.img

```sh
curl -X POST -H "Authorization: Bearer $TOKEN" \
  https://api.github.com/repos/zhao20100913/Xiaomi-Pad-6-Pro-steamos/actions/workflows/chromaos-build.yml/dispatches \
  -d '{"ref":"main","inputs":{"kernel_run":"47496537649","partlabel":"lqr_ab12cd34ef56","imgpath":"/chroma-liuqin/fydeos.img","mode":"loopback","size_gb":"20","release_tag":""}}'
```

产物在 `chromaos-liuqin` artifact 的 `abl/` 下：`chroma-boot.img`、`liuqin-abl.dtb`、
`chroma-bootargs.txt`（cmdline 全文，排错先看它）。

### 4. 在 Rec 里把镜像放进去

```sh
adb push fydeos.img.gz /tmp/fydeos.img.gz
adb shell '
  set -e
  P=/dev/disk/by-partlabel/lqr_ab12cd34ef56
  mkdir -p /mnt/chroma-host && mount -t ext4 "$P" /mnt/chroma-host
  mkdir -p /mnt/chroma-host/chroma-liuqin
  gunzip -c /tmp/fydeos.img.gz > /mnt/chroma-host/chroma-liuqin/fydeos.img
  sync && umount /mnt/chroma-host
'
```

20 GiB 的盘解开后是 20 GiB 实占，分区要给够。

### 5. 刷 boot.img 到 linux_boot

Rec 里直接写：

```sh
adb push chroma-boot.img /tmp/chroma-boot.img
adb shell 'dd if=/tmp/chroma-boot.img of=/dev/block/by-name/linux_boot bs=4M'
```

或者重启到 Bootloader 用 fastboot：

```sh
fastboot flash linux_boot chroma-boot.img
fastboot reboot
```

### 6. 重启并观察

cmdline 里已经带了 `console=tty0 loglevel=7`，屏幕上会直接滚日志：

- 卡在 `Found host partition` → PARTLABEL 填错了；
- 卡在 `Could not locate disk image` → 镜像路径/分区里没放对；
- 卡在 `Attaching loopback image` → 分区剩余空间或镜像不完整。

## 还没验证的部分

- 一个步骤都没在真机上跑过；
- kit 内核 + ChromaOS initrd 的组合没试过（内核版本 7.3.6，镜像里的模块也是这个版本）；
- Rec 里有没有 `gunzip` / `mount` 取决于安装器带的那个 Rec，没有就用 fastboot 路线刷 boot，
  镜像改用 PC 侧 `adb push` 到 /sdcard 再解压；
- `linux_boot` 被安装器登记的系统占用时，写之前先确认没有别的系统在用它。
