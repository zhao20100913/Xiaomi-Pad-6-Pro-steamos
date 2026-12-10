FydeOS / ChromaOS for Xiaomi Pad 6 Pro (liuqin, SM8475)

内核   : 7.3.6-liuqin-fedora-g6456425f8a7d（liuqin-linux-kit）
用户态 : FydeOS v23.1 Preview1 VMware ARM64（官方 vmdk）
设备包 : device-xiaomi-liuqin（systemd-boot，ESP 子目录 chroma-liuqin）

资产
  fydeos.img.gz                loopback 磁盘镜像（20 GiB 稀疏盘，gz 压缩）
  esp.tar.zst                  要放到 ESP 的启动树：loader.conf + Image + initrd + dtb
  chroma-boot.img              B 路线：ABL 直接启的 boot.img（kit 内核 + ChromaOS initrd）
  chroma-bootargs.txt          B 路线：boot.img 里实际烧进去的 cmdline
  liuqin-abl.dtb               B 路线：带 msm-id/board-id 的 ABL DTB
  initrd-chroma.img            ChromaOS 的 initramfs 原件
  SHA256SUMS.txt               校验

两条路
  A（UEFI）：esp.tar.zst 放 ESP + fydeos.img 放 gin_data 分区
  B（ABL） ：安装器只当分区工具，chroma-boot.img 刷 linux_boot，
             镜像放 /chroma-liuqin/fydeos.img，步骤见 docs/chromaos-abl-install.md
  chroma-boot.img 里的 chroma.partlabel 是构建时的输入；安装器建的分区叫
  lqr_<12位hex>，要用实际名字重出一份。

注意
  镜像由 Project-ChromaOS 官方工具链离线组装，**还没有在真机上启动过**。
  上机前先确认平板上 ESP 分区与 win_data 数据分区的实际位置，见仓库 HANDOFF.md。
