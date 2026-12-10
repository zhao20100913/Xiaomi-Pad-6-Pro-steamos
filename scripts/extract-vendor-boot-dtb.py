#!/usr/bin/env python3
"""从 Android vendor_boot.img 里抠出 DTB（UEFI 路线要的 liuqin-cape.dtb）。

vendor_boot 头 v3/v4 布局：magic[8] version[4] page_size[4] kernel_addr[4]
ramdisk_addr[4] vendor_ramdisk_size[4] cmdline[2048] tags_addr[4] name[16]
header_size[4] dtb_size[4] dtb_addr[8]。DTB 在 vendor ramdisk 之后按页对齐。

用法： extract-vendor-boot-dtb.py <vendor_boot.img> <输出.dtb>
"""
import struct
import sys
from pathlib import Path


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    img, out = Path(sys.argv[1]), Path(sys.argv[2])
    with img.open("rb") as f:
        hdr = f.read(4096)
        if hdr[:8] != b"VNDRBOOT":
            raise SystemExit(f"{img}: 不是 vendor_boot 镜像（magic={hdr[:8]!r}）")
        page = struct.unpack_from("<I", hdr, 12)[0]
        vrs = struct.unpack_from("<I", hdr, 24)[0]
        dtsz = struct.unpack_from("<I", hdr, 2100)[0]
        dtaddr = struct.unpack_from("<Q", hdr, 2104)[0]
        if dtsz == 0:
            raise SystemExit(f"{img}: 头部没有 DTB（dtb_size=0）")
        off = (page + vrs + page - 1) // page * page
        f.seek(off)
        dtb = f.read(dtsz)
    if dtb[:4] != b"\xd0\x0d\xfe\xed":
        raise SystemExit(f"{img}: offset {off} 处不是 FDT（{dtb[:4].hex()}）")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(dtb)
    magic = dtb.count(b"\xd0\x0d\xfe\xed")
    print(f"page={page} vendor_ramdisk={vrs} dtb_offset={off} dtb_size={dtsz} "
          f"dtb_addr={hex(dtaddr)} 内含 {magic} 个 DTB 头")
    print(f"写出 {out}（{len(dtb)} 字节）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
