# 首启采集清单（v0.2.0-kit）

> 目标：用最少步骤判断「到底卡在哪一层」，每一步都能回退。
> 只刷 `boot_a`；Android 与 `boot_b` 不动。

## 0. 刷之前

- 电量 > 50%，USB 线是数据线，PC 装好 platform-tools。
- 平板当前能进 fastboot：`fastboot devices` 有序列号。
- 确认分区：`fastboot getvar current-slot` 应为 `a`。

## 1. 刷

```bash
sha256sum -c boot-steamos-kit.img.sha256
fastboot flash boot_a boot-steamos-kit.img
fastboot reboot
```

## 2. 看屏幕，记下属于哪种

| 现象 | 含义 | 下一步 |
| --- | --- | --- |
| 黑屏，但过 10–20 秒有背光/开机 logo 变化 | 内核起了，显示或 initramfs 卡住 | 接键盘/OTG，看第 3 步 |
| 一直停在 fastboot/小米 logo | ABL 拒绝 DTB 或内核没起来 | 直接回滚（第 5 步），把现象告我 |
| 出现 TTY 登录提示 | 最理想 | 第 3 步登录 |
| 花屏/闪一下就黑 | 面板时序或 DPU 问题 | 回滚，保留现象 |

## 3. 登录后（`steamos` / `steamos`）

一条一条跑，把输出整段发我：

```bash
uname -a
cat /proc/cmdline
dmesg | grep -iE 'panel|drm|adreno|gpu|novatek|wcn|ath11k' | head -60
systemctl --failed
ip a
ls /usr/lib/modules/
cat /sys/class/drm/card0/device/modalias 2>/dev/null
```

## 4. 判断显示与 GPU

```bash
ls /dev/dri/                     # 应有 card0 / renderD128
cat /sys/class/drm/card0-*/status 2>/dev/null
dmesg | grep -i 'simple-framebuffer\|msm'
```

## 5. 回滚（任何时候）

```bash
# PC
fastboot flash boot_a <上游 v0.6.0 的 boot.img>
fastboot reboot
# 平板 Ubuntu 里（回到 Ubuntu 后）
sudo bash stage-steamos.sh --rollback
```

## 6. 已知与本次无关的预期

- Wi-Fi / 音频这一版大概率不可用（initramfs 缺 WCN6855 固件与 tplg，见 `docs/status.md`）。
- x86 游戏跑不了（没有 FEX/Proton）。
- 首启默认 `multi-user.target`，不会自动进桌面；桌面要手动 `systemctl start sddm`。
