#!/usr/bin/env python3
"""The host half of tests/try_write.sh.

    uart_try_write_host.py <tty> <chip> <probe>

Opens the DK's virtual COM port raw at 115200 baud, resets the board through the probe, and reads the banner, 256 bytes, the 259 octets of a
packet sent whole and the line of counts the probe prints (uart_try_write.nv).  Exits 0 when the bytes are the values 0 to 255 in order, the
packet follows them, the transmitter answered -1 at least once and refused a second offer of the packet while it went.
"""
import os
import re
import select
import subprocess
import sys
import termios
import time


def main():
    tty, chip, probe = sys.argv[1], sys.argv[2], sys.argv[3]
    fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0
    attrs[1] = 0
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL | termios.CRTSCTS
    attrs[3] = 0
    attrs[4] = attrs[5] = termios.B115200
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIOFLUSH)
    subprocess.run(["probe-rs", "reset", "--chip", chip, "--probe", probe], check=False, capture_output=True)
    data = b""
    t0 = time.monotonic()
    while time.monotonic() - t0 < 6.0 and not re.search(rb"try_write \d{10} \d{10} \d{10}\n", data):
        rl, _, _ = select.select([fd], [], [], 0.05)
        if fd in rl:
            data += os.read(fd, 4096)
    os.close(fd)
    marker = b"try_write ready\n"
    at = data.find(marker)
    if at < 0:
        print("no banner; got %d bytes" % len(data))
        return 1
    body = data[at + len(marker):]
    m = re.search(rb"\ntry_write (\d{10}) (\d{10}) (\d{10})\n", body)
    if m is None:
        print("no line of counts")
        return 1
    payload = body[:m.start()]
    offers, busy, refused = int(m.group(1)), int(m.group(2)), int(m.group(3))
    print("%d bytes, %d offers, %d answered -1" % (len(payload), offers, busy))
    if payload != bytes(range(256)) + bytes((7 * k) & 255 for k in range(259)):
        print("the bytes are not 0 to 255 in order and the packet of 259 octets")
        return 1
    if refused != 1:
        print("the second offer of the packet was not refused while it went")
        return 1
    if busy < 1:
        print("the call never answered -1")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
