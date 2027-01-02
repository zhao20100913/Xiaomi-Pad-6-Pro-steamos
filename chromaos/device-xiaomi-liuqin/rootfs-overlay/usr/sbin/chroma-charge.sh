#!/bin/sh
# Safe PD input-current-limit alignment for liuqin (fix10).
# Must live on ROOT-A (/usr/sbin) - /usr/local is overmounted from STATE dev_image.
# Only raises a writable input_current_limit up to UCSI-advertised current_max
# (capped at 3A). Never exceeds the negotiated PD contract and never lowers.

HIST=/mnt/stateful_partition/chroma-debug/charge-history.log
LOCAL_DIR=/mnt/stateful_partition/chroma-debug
HOST_DIR=/mnt/chroma_host/chroma-liuqin
LAST_SIG=""

mkdir -p "$LOCAL_DIR" 2>/dev/null

num_ok() {
  case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac
}

snapshot() {
  UCSI_MAX=0
  for f in /sys/class/power_supply/ucsi-source-psy*/current_max; do
    [ -r "$f" ] || continue
    v=$(cat "$f" 2>/dev/null)
    num_ok "$v" || continue
    if [ "$v" -gt "$UCSI_MAX" ]; then UCSI_MAX=$v; fi
  done

  ACTION="none"
  TARGET=$UCSI_MAX
  if [ "$TARGET" -gt 3000000 ]; then TARGET=3000000; fi
  USB=/sys/class/power_supply/qcom-battmgr-usb
  CUR=$(cat "$USB/input_current_limit" 2>/dev/null)
  num_ok "$CUR" || CUR=0
  if [ -d "$USB" ] && [ -w "$USB/input_current_limit" ] && [ "$TARGET" -ge 500000 ] && [ "$CUR" -lt "$TARGET" ]; then
    if [ "$(cat "$USB/online" 2>/dev/null)" = "1" ]; then
      if ( echo "$TARGET" > "$USB/input_current_limit" ) 2>/dev/null; then
        NEW_CUR=$(cat "$USB/input_current_limit" 2>/dev/null)
        num_ok "$NEW_CUR" || NEW_CUR=0
        if [ "$NEW_CUR" -gt "$CUR" ] && [ "$NEW_CUR" -lt "$TARGET" ]; then
          ACTION="CLAMPED_BY_DRIVER_OK input_current_limit $CUR -> req $TARGET (driver kept $NEW_CUR, PD charging OK, ucsi_max=$UCSI_MAX)"
          CUR=$NEW_CUR
        else
          ACTION="OK set input_current_limit $CUR -> $NEW_CUR (ucsi_max=$UCSI_MAX)"
          CUR=$NEW_CUR
        fi
      else
        AFTER=$(cat "$USB/input_current_limit" 2>/dev/null)
        num_ok "$AFTER" || AFTER=$CUR
        if [ "$AFTER" -gt "$CUR" ]; then
          ACTION="CLAMPED_BY_DRIVER_OK input_current_limit $CUR -> req $TARGET (driver kept $AFTER, ucsi_max=$UCSI_MAX)"
        else
          ACTION="UNCHANGED input_current_limit stays $CUR (driver clamp, ucsi_max=$UCSI_MAX)"
        fi
      fi
      if [ -w "$USB/current_max" ]; then
        CM=$(cat "$USB/current_max" 2>/dev/null)
        num_ok "$CM" || CM=0
        if [ "$CM" -lt "$TARGET" ]; then
          ( echo "$TARGET" > "$USB/current_max" ) 2>/dev/null || true
        fi
      fi
    fi
  fi

  SIG="$UCSI_MAX:$CUR:$TARGET"
  if [ "$ACTION" != "none" ] || [ "$SIG" != "$LAST_SIG" ]; then
    echo "$(cat /proc/uptime 2>/dev/null) ucsi_max=$UCSI_MAX cur=$CUR target=$TARGET $ACTION" >> "$HIST"
    LAST_SIG=$SIG
  fi

  TMP="$LOCAL_DIR/charge-status.txt.tmp"
  OUT="$LOCAL_DIR/charge-status.txt"
  {
    echo "uptime=$(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
    echo "result: ucsi_max=$UCSI_MAX target=$TARGET action=$ACTION"
    for d in /sys/class/power_supply/*; do
      [ -d "$d" ] || continue
      echo "--- $d (writable: $( [ -w "$d" ] && echo yes || echo no ))"
      cat "$d/uevent" 2>/dev/null
      for a in input_current_limit current_max charge_control_limit charge_control_start_threshold charge_control_end_threshold charging_enabled; do
        if [ -e "$d/$a" ]; then
          echo "  attr $a=$(cat "$d/$a" 2>/dev/null) writable=$( [ -w "$d/$a" ] && echo 1 || echo 0 )"
        fi
      done
    done
    echo "--- typec ports"
    for p in /sys/class/typec/port*; do
      [ -d "$p" ] || continue
      case "$p" in *-partner) continue ;; esac
      echo "$p power_role=$(cat "$p/power_role" 2>/dev/null) data_role=$(cat "$p/data_role" 2>/dev/null) vconn_role=$(cat "$p/vconn_source" 2>/dev/null)"
      for sub in "$p"/*-partner; do
        [ -d "$sub" ] || continue
        echo "  partner $sub: $(ls "$sub" 2>/dev/null | tr '\n' ' ')"
        for uf in "$sub"/*_uevent "$sub"/uevent; do
          [ -f "$uf" ] && cat "$uf" 2>/dev/null
        done
      done
    done
    echo "--- usb power delivery class"
    ls -la /sys/class/usb_power_delivery/ 2>&1 | head -10
    echo "--- charger pd info (usb0/power_supply or debugfs)"
    ls /sys/kernel/debug/usb/ 2>/dev/null | head -10
  } > "$TMP" 2>&1
  mv "$TMP" "$OUT" 2>/dev/null || true

  if [ -d "$HOST_DIR" ]; then
    cp "$OUT" "$HOST_DIR/charge-status.txt.tmp" 2>/dev/null && \
      mv "$HOST_DIR/charge-status.txt.tmp" "$HOST_DIR/charge-status.txt" 2>/dev/null || true
  fi
}

sleep 5
while :; do
  snapshot
  sleep 15
done
