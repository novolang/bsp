#!/usr/bin/env python3
"""The host half of the J-Link serial port matrix: which writes the DK's virtual COM port forwards.

    vcom_matrix.py <tty> <probe-serial> [<case> ...]

The board runs tests/uart_echo_poll.nv built with --hci-uart=physical, which sends every byte it
receives back.  Each case opens the port raw at 115200, writes a counting pattern, waits up to
1.5 s for the echo, and prints one line:

    case=<name> size=<n> echoed=<n> wrong=<n> probe=<up|gone>

A case name is <size>-<mode>-<flow>: size is the bytes written (64, 65, 128, 256); mode is `one`
(a single write), `p64` (writes of 64 bytes back to back), `p63`, `p32`, `trickle` (writes of 16
bytes 20 ms apart), `slow` (one byte every 2 ms) or `mix` (twenty writes of 64 bytes, one write of
<size> bytes, twenty more of 64 bytes, back to back, so that the board is sending the echo of the
first ones while the long write arrives; echoed counts against the whole stream); flow is `rts`
(hardware flow control on) or `nofc`.  With no case given the script runs the safe ones first and the single writes of more than
64 bytes last, and stops at the first case after which the probe is no longer on the USB bus (the
probe's serial number is looked up in /sys/bus/usb/devices).  It never resets the probe.
"""
import os
import select
import sys
import termios
import time


def probe_up(serial):
    base = "/sys/bus/usb/devices"
    for d in os.listdir(base):
        try:
            with open(os.path.join(base, d, "serial")) as f:
                if f.read().strip() == serial:
                    return True
        except OSError:
            continue
    return False


def pieces(mode, size):
    if mode == "one":
        return [(size, 0.0)]
    if mode == "mix":
        return [(64, 0.0)] * 20 + [(size, 0.0)] + [(64, 0.0)] * 20
    step, pause = {"p64": (64, 0.0), "p63": (63, 0.0), "p32": (32, 0.0),
                   "trickle": (16, 0.020), "slow": (1, 0.002)}[mode]
    out = []
    left = size
    while left > 0:
        out.append((min(step, left), pause))
        left -= step
    return out


def run_case(tty, serial, name):
    size_s, mode, flow = name.split("-")
    plan = pieces(mode, int(size_s))
    size = sum(n for n, _ in plan)
    fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0
    attrs[1] = 0
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL | (termios.CRTSCTS if flow == "rts" else 0)
    attrs[3] = 0
    attrs[4] = attrs[5] = termios.B115200
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIOFLUSH)
    time.sleep(0.2)
    pattern = bytes((i * 7 + 3) & 0xFF for i in range(size))
    got = bytearray()
    at = 0
    t_end = time.monotonic() + 30
    for n, pause in plan:
        try:
            os.write(fd, pattern[at:at + n])
        except OSError as e:
            print(f"case={name} write error {e}")
            break
        at += n
        t_pause = time.monotonic() + pause
        while time.monotonic() < t_pause:
            if select.select([fd], [], [], 0.001)[0]:
                got += os.read(fd, 4096)
    last = time.monotonic()
    while time.monotonic() - last < 1.5 and len(got) < size and time.monotonic() < t_end:
        if select.select([fd], [], [], 0.05)[0]:
            chunk = os.read(fd, 4096)
            if chunk:
                got += chunk
    try:
        os.close(fd)
    except OSError:
        pass
    wrong = sum(1 for a, b in zip(pattern, got) if a != b)
    time.sleep(0.5)
    up = probe_up(serial)
    print(f"case={name} size={size} echoed={len(got)} wrong={wrong} probe={'up' if up else 'gone'}", flush=True)
    return up


def main():
    tty, serial = sys.argv[1], sys.argv[2]
    cases = sys.argv[3:]
    if not cases:
        safe = [f"{s}-{m}-{f}" for f in ("nofc", "rts") for m in ("slow", "trickle", "p32", "p63", "p64") for s in (64, 128, 256)]
        safe += ["64-one-nofc", "64-one-rts"]
        risky = [f"{s}-one-{f}" for f in ("nofc", "rts") for s in (65, 66, 70, 100, 127, 128, 129, 200, 256, 512, 513, 1024, 4096)]
        risky += [f"{s}-mix-{f}" for f in ("nofc", "rts") for s in (200, 512)]
        cases = safe + risky
    for c in cases:
        if not run_case(tty, serial, c):
            print("probe left the bus: stopping")
            sys.exit(2)


main()
