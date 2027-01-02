#!/bin/sh
# Safe PD input-current-limit alignment for liuqin:
# Qualcomm battmgr-usb can stay on SDP (0.4A/0.5A) even when UCSI negotiated a
# higher PD contract. Only raise the kernel's writable input_current_limit up to
# the UCSI-advertised current_max (capped at 3A) - never above what PD negotiated.

STATUS_DIR=/mnt/stateful_partition/chroma-debug
HIST="$STATUS_DIR/charge-history.log"
LAST_SIG=""

mkdir -p "$STATUS_DIR" 2>/dev/null

while :; do
  sleep 20
  if [ -d /mnt/chroma_host/chroma-liuqin ]; then
    STATUS_DIR=/mnt/chroma_host/chroma-liuqin
  fi
  OUT="$STATUS_DIR/charge-status.txt"
  USB=/sys/class/power_supply/qcom-battmgr-usb
  UCSI_MAX=0

  {
    echo "uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
    for d in /sys/class/power_supply/qcom-battmgr-usb /sys/class/power_supply/ucsi-source-psy*; do
      [ -d "$d" ] || continue
      echo "--- $d"
      cat "$d/uevent" 2>/dev/null
    done
    for d in /sys/class/typec/port0 /sys/class/typec/port0-partner; do
      [ -d "$d" ] || continue
      echo "--- $d power_role=$(cat $d/power_role 2>/dev/null) data_role=$(cat $d/data_role 2>/dev/null)"
    done
    echo "--- input_current_limit checks"
  } > "$OUT.tmp" 2>/dev/null

  for f in /sys/class/power_supply/ucsi-source-psy*/current_max; do
    [ -r "$f" ] || continue
    v=$(cat "$f" 2>/dev/null)
    case "$v" in ''|*[!0-9]*) continue ;; esac
    if [ "$v" -gt "$UCSI_MAX" ]; then UCSI_MAX=$v; fi
  done

  if [ -r "$USB/input_current_limit" ]; then
    CUR=$(cat "$USB/input_current_limit" 2>/dev/null)
  else
    CUR=0
  fi
  case "$CUR" in ''|*[!0-9]*) CUR=0 ;; esac

  TARGET=$UCSI_MAX
  if [ "$TARGET" -gt 3000000 ]; then TARGET=3000000; fi

  if [ -d "$USB" ] && [ -w "$USB/input_current_limit" ] && [ "$TARGET" -ge 500000 ] && [ "$CUR" -lt "$TARGET" ]; then
    ONLINE=$(cat "$USB/online" 2>/dev/null)
    if [ "$ONLINE" = "1" ]; then
      if ( echo "$TARGET" > "$USB/input_current_limit" ) 2>/dev/null; then
        echo "OK set input_current_limit $CUR -> $TARGET (ucsi_max=$UCSI_MAX)" >> "$OUT.tmp"
        echo "$(cat /proc/uptime) set input_current_limit $CUR -> $TARGET" >> "$HIST"
      else
        echo "FAIL set input_current_limit $CUR -> $TARGET" >> "$OUT.tmp"
      fi
      if [ -w "$USB/current_max" ]; then
        CM=$(cat "$USB/current_max" 2>/dev/null)
        case "$CM" in ''|*[!0-9]*) CM=0 ;; esac
        if [ "$CM" -lt "$TARGET" ]; then
          ( echo "$TARGET" > "$USB/current_max" ) 2>/dev/null || true
        fi
      fi
    fi
  else
    echo "no change: ucsi_max=$UCSI_MAX cur_in_limit=$CUR writable=$([ -w "$USB/input_current_limit" ] && echo 1 || echo 0)" >> "$OUT.tmp"
  fi

  mv "$OUT.tmp" "$OUT" 2>/dev/null || true
done
