#!/bin/sh
# liuqin fix11: backend expected by Chrome fydeos_dev_mode.cc (getDevModeSwitchSupported
# checks /usr/sbin/crossystem_mode-switch.sh exists; toggle runs it with enable-dev_mode /
# disable-dev_mode). Chrome UI devMode flag is also enabled via --enable-features in
# /etc/chrome_dev.conf (see device.yaml chrome.add_flags).
set +e

MODE="$1"
STATE_DIR=/mnt/stateful_partition/unencrypted/preserve
STATE_ETC=/mnt/stateful_partition/etc

mkdir -p "$STATE_DIR" "$STATE_ETC" 2>/dev/null || true

case "$MODE" in
  enable-dev_mode)
    echo 1 > "$STATE_DIR/.fydeos_dev_mode" 2>/dev/null || true
    touch "$STATE_DIR/.enable_dev_mode" 2>/dev/null || true
    for f in /etc/chrome_dev.conf "$STATE_ETC/chrome_dev.conf"; do
      [ -f "$f" ] || continue
      if ! grep -q 'system-developer-mode' "$f" 2>/dev/null; then
        echo '--enable-features=system-developer-mode,ArcAdbSideloading' >> "$f" 2>/dev/null || true
      fi
    done
    /usr/bin/crossystem cros_debug=1 >/dev/null 2>&1 || true
    logger -t fydeos_dev_mode "liuqin enable-dev_mode applied" 2>/dev/null || true
    exit 0
    ;;
  disable-dev_mode)
    echo 0 > "$STATE_DIR/.fydeos_dev_mode" 2>/dev/null || true
    rm -f "$STATE_DIR/.enable_dev_mode" 2>/dev/null || true
    /usr/bin/crossystem cros_debug=0 >/dev/null 2>&1 || true
    logger -t fydeos_dev_mode "liuqin disable-dev_mode requested" 2>/dev/null || true
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
