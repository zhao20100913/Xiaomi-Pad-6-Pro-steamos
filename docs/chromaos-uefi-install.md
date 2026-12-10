# ChromaOS 上机：A 路线（UEFI + systemd-boot）

> 目标：让平板的 ABL 先起 UEFI（Mu-Silicium），由 UEFI 读 ESP 上的 systemd-boot，
> 再按 `loader.conf` 起 ChromaOS。
> 产物：`liuqin-uefi-<TARGET>` artifact（`liuqin-uefi.7z`，密码是派工作流时填的
> `artifact_password`，默认 `liuqin-uefi-local`），里面是
> `Mu-liuqin.img` + `SILICIUM_UEFI.fd` + `SHA256SUMS.txt`。

## 为什么 A 路线是「RAM 启动」而不是刷分区

上游的 stage-1 把固件打成 Android boot v4 镜像，**用 `fastboot boot` 直接进内存**，
不写任何分区。第一次上机这样最安全：出问题断电就回到原样。

## 需要准备两块东西

| 东西 | 内容 | 要求 |
| --- | --- | --- |
| ESP（FAT32） | `esp.tar.zst` 解到分区根：`EFI/`、`loader/`、`chroma-liuqin/` | 分区大小 ≥ 200 MB |
| 数据分区 | `fydeos.img.gz` 解成 `/chroma-liuqin/fydeos.img` | ext4/ntfs 都行，容量 ≥ 20 GiB |

数据分区的 **GPT 名**要和 ESP 里 `loader.conf` 的 `chroma.partlabel=` 对上：

- 建工作流时 `partlabel` 填了 `chroma`：分区名必须正好是 `chroma`；
- 填 `auto`：不传 `chroma.partlabel`，由 init 自己探
  `win_data / Data / userdata / chroma / linux`；
- 默认值 `chroma` 是为了和 B 路线共用一个输入。

## 步骤

### 1. 准备 ESP 与数据分区

分区可以用 kit 安装器当纯分区工具（读 GPT → 不选系统 → 新建分区 → 执行后留在 Rec），
也可以用平板现有的分区。建完记下名字：

```sh
adb shell 'ls -l /dev/disk/by-partlabel'
```

### 2. 铺文件

Rec 或任何能 ADB 的环境里：

```sh
# ESP
adb push esp.tar.zst /tmp/esp.tar.zst
adb shell 'mkdir -p /mnt/esp && mount -t vfat /dev/disk/by-partlabel/你的ESP /mnt/esp \
  && tar -xzf /tmp/esp.tar.zst -C /mnt/esp && sync && umount /mnt/esp'

# 数据分区
adb push fydeos.img.gz /tmp/fydeos.img.gz
adb shell 'mkdir -p /mnt/data && mount -t ext4 /dev/disk/by-partlabel/你的数据分区 /mnt/data \
  && mkdir -p /mnt/data/chroma-liuqin \
  && gunzip -c /tmp/fydeos.img.gz > /mnt/data/chroma-liuqin/fydeos.img \
  && sync && umount /mnt/data'
```

### 3. 进 UEFI（RAM 启动）

```sh
fastboot boot Mu-liuqin.img
```

成功标志：屏幕离开小米 logo，出现 UniXNU 菜单，能看到我们 ESP 上的 systemd-boot 入口。

### 4. 从 UEFI 启动 ChromaOS

菜单里选 ChromaOS / systemd-boot → 它会按 `loader.conf` 加载
`chroma-liuqin/Image` + initrd + dtb，cmdline 里带着 `chroma.partlabel`、
`chroma.img=/chroma-liuqin/fydeos.img`、`chroma.rootpart=3`。

屏幕会直接滚日志（`console=tty0 loglevel=7`）：

- `Timed out waiting for host partition` → PARTLABEL 和分区名对不上；
- `Could not locate disk image` → 路径不对或文件没解开；
- `Attaching loopback image` 之后失败 → 镜像不完整。

## 还没验证的部分

- UEFI 固件是我们自己在 `uefi-liuqin.yml` 里编的（上游平台 + 原厂 ROM 现取的
  `liuqin-cape.dtb` 与 `uefi.elf`），**没有在真机上跑过**；
- `fastboot boot` 能不能被当前 ABL 接受（解锁状态、vbmeta）没验；
- UEFI 里的 DTB 是原厂 vendor_boot 里那个 14 合 1 的 blob，ABL 会按
  msm-id/board-id 挑一个，我们没逐条核对匹配关系。
