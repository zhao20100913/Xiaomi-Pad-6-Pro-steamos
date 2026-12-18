#!/bin/sh
# 调试用：换根后由 upstart 启动，把内核 ring buffer 持续写进宿主分区。
# 宿主分区在 ChromaOS init 里被挂到 /mnt/chroma_host（若 /mnt/windata 存在则那里）。
LOG=/mnt/chroma_host/chroma-liuqin/kernel-live2.log
[ -d /mnt/chroma_host/chroma-liuqin ] || LOG=/mnt/windata/chroma-liuqin/kernel-live2.log
[ -d "$(dirname "$LOG")" ] || exit 0
while true; do
  dmesg 2>/dev/null | tail -c 400000 > "$LOG"
  sleep 0.5
done
