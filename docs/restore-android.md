# 把 Android 装回去（再刷 GSI）

> 现状：平板分区已经被 Linux 占用/覆盖，`system` 等动态分区不在了。
> GSI 是 Android 的 system 镜像，必须先有 Android 的 boot/vendor/super 才能刷。

## 1. 取原厂 fastboot ROM

- 页面：https://www.cpidmi.com/xiaomi-pad-6-pro-liuqin-os2-0-6-0-vmycnxm-15675
- 包名：`liuqin_images_OS2.0.6.0.VMYCNXM_20250318.0000.00_15.0_cn_c29f6de5df.tgz`
- 大小：7,087,928,263 B
- SHA256：`af7bd8c434ed6811e3e2fe17db165472e69c94001cea679c8b20e931de4f51cc`

也可以让 kit 帮你下（校验同样固定）：

```sh
git clone https://github.com/wkai343/liuqin-linux-kit.git && cd liuqin-linux-kit
devbox run fetch-rom
# 完整包会落在 inputs/downloads/stock-rom/
```

## 2. 解包并刷回 Android

tgz 解开后是 `liuqin_images_OS2.0.6.0.VMYCNXM_15.0/images/`，里面有 `super.img`、
`boot.img`、`dtbo.img`、`vbmeta.img`、`vendor_boot.img`、`NON-HLOS.bin` 等，以及
小米的 `flash_all.sh`。

```bash
tar -xzf liuqin_images_OS2.0.6.0.VMYCNXM_*.tgz
cd liuqin_images_OS2.0.6.0.VMYCNXM_15.0/images

fastboot devices
fastboot flash boot boot.img
fastboot flash dtbo dtbo.img
fastboot flash vbmeta vbmeta.img
fastboot flash vendor_boot vendor_boot.img
fastboot reboot fastboot          # fastbootd
fastboot flash super super.img    # 大文件，几分钟
fastboot -w
fastboot reboot
```

> 小米 ROM 自带的 `flash_all.sh` 会刷更全的镜像（含 modem、cust 等），能用就用它，
> 上面只是最小恢复路径。

## 3. 再刷铝 OS

Android 能正常开机后，按 [gsi/FLASH.md](../gsi/FLASH.md)：

```bash
fastboot --disable-verity --disable-verification flash vbmeta vbmeta.img
fastboot reboot fastboot
fastboot delete-logical-partition system_a || true
cat system.sparse.img.part-* > system.sparse.img
fastboot flash system system.sparse.img
fastboot -w
fastboot reboot
```
