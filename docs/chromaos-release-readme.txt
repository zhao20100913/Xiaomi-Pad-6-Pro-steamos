FydeOS / ChromaOS for Xiaomi Pad 6 Pro (liuqin, SM8475)

内核   : 7.3.6-liuqin-fedora-g6456425f8a7d（liuqin-linux-kit）
用户态 : FydeOS v23.1 Preview1 VMware ARM64（官方 vmdk）
设备包 : device-xiaomi-liuqin（systemd-boot，ESP 子目录 chroma-liuqin）

资产
  fydeos.img.gz                loopback 磁盘镜像（20 GiB 稀疏盘，gz 压缩）
  esp.tar.zst                  要放到 ESP 的启动树：loader.conf + Image + initrd + dtb
  SHA256SUMS.txt               校验

注意
  镜像由 Project-ChromaOS 官方工具链离线组装，**还没有在真机上启动过**。
  上机前先确认平板上 ESP 分区与 win_data 数据分区的实际位置，见仓库 HANDOFF.md。
