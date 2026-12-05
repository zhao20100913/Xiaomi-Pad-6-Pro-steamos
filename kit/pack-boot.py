#!/usr/bin/env python3
"""pack-boot.py —— 用上游 v0.6.0 boot.img 的头部当模板，换成 kit 的内核/DTB/initramfs。

为什么复用头部而不是从零构造：ABL 对 v2 头部的地址字段、page size、os_version
都有既定用法，上游这份头已经在 liuqin 上被真机启动验证过。我们只替换三段载荷
（kernel.gz / ramdisk / dtb），其余字段原样保留。

段顺序（AOSP boot v2）：header | kernel | ramdisk | second | recovery_dtbo | dtb
"""
import argparse
import gzip
import struct
import sys

MAGIC = b'ANDROID!'
HDR_ID_OFF = 576


def u32(buf, off):
    return struct.unpack_from('<I', buf, off)[0]


def p32(buf, off, val):
    struct.pack_into('<I', buf, off, val)


def align(n, page):
    return (n + page - 1) // page * page


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--orig', required=True, help='上游 boot.img（只取头部与地址字段）')
    ap.add_argument('--kernel', required=True, help='未压缩 Image，脚本内部 gzip')
    ap.add_argument('--dtb', required=True)
    ap.add_argument('--ramdisk', required=True)
    ap.add_argument('--cmdline-file')
    ap.add_argument('--output', required=True)
    args = ap.parse_args()

    orig = bytearray(open(args.orig, 'rb').read())
    if bytes(orig[:8]) != MAGIC:
        raise SystemExit('模板不是 Android boot image')
    page = u32(orig, 36)
    version = u32(orig, 40)
    if version != 2:
        raise SystemExit(f'模板 header 是 v{version}，这里只处理 v2')

    kernel = gzip.compress(open(args.kernel, 'rb').read(), compresslevel=9, mtime=0)
    ramdisk = open(args.ramdisk, 'rb').read()
    dtb = open(args.dtb, 'rb').read()
    if dtb[:4] != b'\xd0\x0d\xfe\xed':
        raise SystemExit('dtb 魔数不对')

    old = (u32(orig, 8), u32(orig, 16), u32(orig, 24), u32(orig, 1632), u32(orig, 1648))

    header = bytearray(orig[:page])
    p32(header, 8, len(kernel))
    p32(header, 16, len(ramdisk))
    p32(header, 1648, len(dtb))
    if u32(header, 1652) == 0:
        struct.pack_into('<Q', header, 1652, 0x01f00000)
    header[HDR_ID_OFF:HDR_ID_OFF + 32] = b'\0' * 32

    if args.cmdline_file:
        cmd = open(args.cmdline_file, 'rb').read().strip()
        if len(cmd) > 512 + 1024 - 1:
            raise SystemExit('cmdline 超过 512+1024 字节')
        # cmdline[512] 与 extra_cmdline[1024] 在头部里连续，整体清零后整段写入。
        header[64:64 + 512] = b'\0' * 512
        header[608:608 + 1024] = b'\0' * 1024
        header[64:64 + len(cmd)] = cmd

    # 按原图顺序取 second / recovery_dtbo 原样保留，其余三段换成新的。
    spans = []
    off = page
    for size in old:
        spans.append((off, size))
        off += align(size, page)
    second = orig[spans[2][0]:spans[2][0] + old[2]]
    dtbo = orig[spans[3][0]:spans[3][0] + old[3]]

    out = bytearray(header)
    for seg in (kernel, ramdisk, second, dtbo, dtb):
        out += seg
        out += b'\0' * (align(len(out), page) - len(out))

    open(args.output, 'wb').write(out)
    print(f'booting image: {len(out)} bytes page={page} kernel.gz={len(kernel)} '
          f'ramdisk={len(ramdisk)} dtb={len(dtb)}')


if __name__ == '__main__':
    sys.exit(main())
