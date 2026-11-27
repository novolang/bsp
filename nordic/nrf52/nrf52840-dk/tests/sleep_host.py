#!/usr/bin/env python3
"""The host half of the sleep probe.

    sleep_host.py <tty> <seconds>

Opens the DK's virtual COM port raw and reads it for <seconds>, noting the
host's monotonic time at which each byte arrives. It prints one line:

    bytes=<n> first=<s> last=<s> mean_interval=<s>

where first and last are seconds from the start of the reading and
mean_interval is (last - first) / (n - 1), or 0 when fewer than two bytes
came.
"""
import os
import select
import sys
import termios
import time


def main():
    tty, seconds = sys.argv[1], float(sys.argv[2])
    fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0
    attrs[1] = 0
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attrs[3] = 0
    attrs[4] = attrs[5] = termios.B115200
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIOFLUSH)

    stamps = []
    t0 = time.monotonic()
    while time.monotonic() - t0 < seconds:
        rl, _, _ = select.select([fd], [], [], 0.05)
        if fd in rl:
            now = time.monotonic() - t0
            for _ in os.read(fd, 4096):
                stamps.append(now)
    os.close(fd)

    n = len(stamps)
    mean = (stamps[-1] - stamps[0]) / (n - 1) if n > 1 else 0.0
    first = stamps[0] if n else 0.0
    last = stamps[-1] if n else 0.0
    print(f"bytes={n} first={first:.3f} last={last:.3f} mean_interval={mean:.4f}")


main()
