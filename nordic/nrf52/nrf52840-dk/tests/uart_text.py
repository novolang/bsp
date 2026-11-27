#!/usr/bin/env python3
"""The host half of the microsecond sleep probe.

    uart_text.py <tty> <seconds>

Opens the DK's virtual COM port raw and reads it for <seconds>, then
prints what came, as text. The port is only ever read: nothing is written
to it.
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

    data = b""
    t0 = time.monotonic()
    while time.monotonic() - t0 < seconds:
        rl, _, _ = select.select([fd], [], [], 0.05)
        if fd in rl:
            data += os.read(fd, 4096)
    os.close(fd)
    sys.stdout.write(data.decode("ascii", "replace"))


main()
