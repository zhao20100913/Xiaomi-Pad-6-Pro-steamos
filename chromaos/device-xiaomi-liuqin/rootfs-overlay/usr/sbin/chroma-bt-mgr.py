#!/usr/bin/python3.11
# liuqin fix12: minimal Linux Bluetooth mgmt helper via ctypes (no external deps).
# Queries ReadIndexList / ReadUnconfIndexList and, in "fix" mode, assigns a stable
# BD_ADDR to unconfigured hci0 (QCA wcn6855 NVM often has 00:00:00:00:00:00) and powers it.
import ctypes
import os
import select
import socket
import struct
import sys
import time

AF_BLUETOOTH = 31
BTPROTO_HCI = 1
HCI_DEV_NONE = 0xFFFF
HCI_CHANNEL_CONTROL = 3

MGMT_OP_READ_INDEX_LIST = 0x0003
MGMT_OP_SET_POWERED = 0x0005
MGMT_OP_READ_UNCONF_INDEX_LIST = 0x0036
MGMT_OP_SET_PUBLIC_ADDRESS = 0x0039

MGMT_EV_CMD_COMPLETE = 0x0001
MGMT_EV_CMD_STATUS = 0x0002

libc = ctypes.CDLL("libc.so.6", use_errno=True)
libc.socket.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_int]
libc.socket.restype = ctypes.c_int
libc.bind.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_uint32]
libc.bind.restype = ctypes.c_int
libc.send.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
libc.send.restype = ctypes.c_ssize_t
libc.recv.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
libc.recv.restype = ctypes.c_ssize_t
libc.close.argtypes = [ctypes.c_int]


def log(msg):
    try:
        up = open("/proc/uptime").read().split()[0]
    except Exception:
        up = "?"
    print(f"[t={up}] {msg}", flush=True)


def open_mgmt():
    fd = libc.socket(AF_BLUETOOTH, socket.SOCK_RAW | socket.SOCK_CLOEXEC, BTPROTO_HCI)
    if fd < 0:
        raise OSError(ctypes.get_errno(), "mgmt socket() failed")
    addr = struct.pack("<HHH", AF_BLUETOOTH, HCI_DEV_NONE, HCI_CHANNEL_CONTROL)
    r = libc.bind(fd, addr, len(addr))
    if r != 0:
        err = ctypes.get_errno()
        libc.close(fd)
        raise OSError(err, "mgmt bind() failed")
    return fd


def send_cmd(fd, opcode, index, payload=b""):
    hdr = struct.pack("<HHH", opcode, index, len(payload))
    msg = hdr + payload
    n = libc.send(fd, msg, len(msg), 0)
    if n != len(msg):
        raise OSError(ctypes.get_errno(), "mgmt send() failed")


def recv_pkt(fd, timeout_ms=1500):
    p = select.poll()
    p.register(fd, select.POLLIN)
    ev = p.poll(timeout_ms)
    if not ev:
        return None
    buf = ctypes.create_string_buffer(8192)
    m = libc.recv(fd, buf, 8192, 0)
    if m <= 0:
        return None
    return buf.raw[:m]


def do_cmd(fd, opcode, index, payload=b"", wait_ms=1500):
    send_cmd(fd, opcode, index, payload)
    deadline = time.time() + wait_ms / 1000.0
    last_status = None
    raw_seen = []
    while True:
        rem_ms = int((deadline - time.time()) * 1000)
        if rem_ms <= 0:
            break
        pkt = recv_pkt(fd, max(50, min(rem_ms, 300)))
        if pkt is None:
            break
        raw_seen.append(pkt.hex())
        if len(pkt) < 9:
            continue
        ev_op, ev_idx, ev_len = struct.unpack("<HHH", pkt[:6])
        body = pkt[6:6 + ev_len]
        if ev_op == MGMT_EV_CMD_COMPLETE and len(body) >= 3:
            cmd_op, status = struct.unpack("<HB", body[:3])
            if cmd_op == opcode:
                return (status, body[3:], raw_seen)
        elif ev_op == MGMT_EV_CMD_STATUS and len(body) >= 3:
            cmd_op, status = struct.unpack("<HB", body[:3])
            if cmd_op == opcode:
                last_status = (status, b"", raw_seen)
                if status != 0:
                    return last_status
    if last_status is not None:
        return last_status
    return (-1, b"", raw_seen)


def parse_index_list(data):
    if len(data) < 2:
        return []
    n = struct.unpack("<H", data[:2])[0]
    out = []
    for i in range(min(n, (len(data) - 2) // 2)):
        out.append(struct.unpack("<H", data[2 + 2 * i:4 + 2 * i])[0])
    return out


def read_lists(fd):
    st, data, raw = do_cmd(fd, MGMT_OP_READ_INDEX_LIST, HCI_DEV_NONE)
    conf = parse_index_list(data) if st == 0 else None
    log(f"ReadIndexList status={st} count={len(conf) if conf is not None else None} indices={conf} raw={raw}")
    st2, data2, raw2 = do_cmd(fd, MGMT_OP_READ_UNCONF_INDEX_LIST, HCI_DEV_NONE)
    unconf = parse_index_list(data2) if st2 == 0 else None
    log(f"ReadUnconfIndexList status={st2} count={len(unconf) if unconf is not None else None} indices={unconf} raw={raw2}")
    return conf, unconf


def read_sysfs_addr():
    try:
        return open("/sys/class/bluetooth/hci0/address").read().strip()
    except Exception as e:
        return f"<err {e}>"


def derive_bdaddr():
    for nic in ("wlan0", "wlan1"):
        try:
            mac = open(f"/sys/class/net/{nic}/address").read().strip()
            parts = [int(x, 16) for x in mac.split(":")]
            if len(parts) == 6 and mac != "00:00:00:00:00:00":
                # Locally administered, unicast, stable across reboots; differ last byte from wlan.
                out = list(parts)
                out[0] = (out[0] & 0xFC) | 0x02
                out[5] = (out[5] ^ 0x5A) & 0xFF
                return ":".join(f"{x:02x}" for x in out)
        except Exception:
            pass
    return "02:15:4a:36:58:6b"


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "query"
    log(f"chroma-bt-mgr start mode={mode} sysfs_addr={read_sysfs_addr()}")
    if not os.path.isdir("/sys/class/bluetooth/hci0"):
        log("hci0 sysfs not present yet")
        return 0
    try:
        fd = open_mgmt()
    except Exception as e:
        log(f"open_mgmt failed: {e}")
        return 1
    try:
        conf, unconf = read_lists(fd)
        if mode == "fix":
            addr = read_sysfs_addr()
            need_fix = False
            if unconf:
                need_fix = True
            if conf is not None and len(conf) == 0 and (unconf is None or not unconf):
                # Index list empty: could still be unconfigured or setup-stuck.
                need_fix = True
            if addr in ("00:00:00:00:00:00", "<err [Errno 2] No such file or directory: '/sys/class/bluetooth/hci0/address'>"):
                need_fix = True
            if need_fix and (conf is None or len(conf) == 0):
                target_idx = unconf[0] if unconf else 0
                bd = derive_bdaddr()
                bd_hex = bd.replace(":", "")
                # mgmt bdaddr on wire is little-endian (reversed from human string).
                wire_bd = bytes.fromhex(bd_hex)[::-1]
                log(f"trying SET_PUBLIC_ADDRESS index={target_idx} bd={bd} wire={wire_bd.hex()}")
                st, data, raw = do_cmd(fd, MGMT_OP_SET_PUBLIC_ADDRESS, target_idx, wire_bd)
                log(f"SET_PUBLIC_ADDRESS status={st} raw={raw}")
                if st != 0:
                    log(f"fallback: hciconfig hci0 bdaddr {bd}")
                    os.system(f"/usr/bin/timeout -k 1 4 /usr/bin/hciconfig hci0 bdaddr {bd} 2>&1")
                time.sleep(0.5)
                log(f"after bdaddr: sysfs_addr={read_sysfs_addr()}")
                conf2, unconf2 = read_lists(fd)
                if conf2 is not None and target_idx in conf2:
                    stp, _, rawp = do_cmd(fd, MGMT_OP_SET_POWERED, target_idx, b"\x01")
                    log(f"SET_POWERED(1) status={stp} raw={rawp}")
                    time.sleep(0.5)
                else:
                    log("target index still not in configured list; trying hciconfig up anyway")
                    os.system("/usr/bin/timeout -k 1 4 /usr/bin/hciconfig hci0 up 2>&1")
            else:
                # Already configured: make sure powered on (non-fatal if policy handles it).
                if conf:
                    stp, _, _ = do_cmd(fd, MGMT_OP_SET_POWERED, conf[0], b"\x01")
                    log(f"already configured idx={conf[0]}, SET_POWERED(1) status={stp}")
        final_conf, final_unconf = read_lists(fd)
        log(f"final lists conf={final_conf} unconf={final_unconf} sysfs_addr={read_sysfs_addr()}")
    finally:
        libc.close(fd)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        log(f"unhandled error: {e}")
        sys.exit(1)
