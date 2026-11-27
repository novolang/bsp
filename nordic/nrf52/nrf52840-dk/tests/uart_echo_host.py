#!/usr/bin/env python3
"""The host half of the UART echo probe.

    uart_echo_host.py <tty> <baud> <bytes> [<pace-ms>]

Opens the DK's virtual COM port raw with hardware flow control and sends
<bytes> bytes of a counting pattern: as fast as the port takes them, or,
with <pace-ms>, one byte every <pace-ms> milliseconds. It reads the echo
until it is complete or one second passes with nothing arriving, and
prints one line:

    sent=<n> echoed=<n> wrong=<n> seconds=<s> bytes_per_s=<r>

`wrong` counts echoed bytes that differ from the pattern at their place; a
byte the board dropped shifts every byte after it, so a drop shows as
`echoed` below `sent` and `wrong` above 0. `seconds` runs from the first
byte written to the last byte read.
"""
import os
import select
import sys
import termios
import time

BAUDS = {115200: termios.B115200, 1000000: termios.B1000000}


def main():
    tty, baud, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    pace = float(sys.argv[4]) / 1000.0 if len(sys.argv) > 4 else 0.0
    fd = os.open(tty, os.O_RDWR | os.O_NOCTTY)
    attrs = termios.tcgetattr(fd)
    attrs[0] = 0                                   # iflag: raw
    attrs[1] = 0                                   # oflag
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL | termios.CRTSCTS
    attrs[3] = 0                                   # lflag
    attrs[4] = attrs[5] = BAUDS[baud]
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    termios.tcflush(fd, termios.TCIOFLUSH)
    time.sleep(0.2)

    pattern = bytes((i * 7 + 3) & 0xFF for i in range(n))
    got = bytearray()
    sent = 0
    t0 = time.monotonic()
    last = t0
    next_send = t0
    while len(got) < n:
        want_write = sent < n and time.monotonic() >= next_send
        rl, wl, _ = select.select([fd], [fd] if want_write else [], [], 0.0005 if pace else 1.0)
        if fd in wl and want_write:
            step = 1 if pace else 64
            sent += os.write(fd, pattern[sent:sent + step])
            if pace:
                next_send = time.monotonic() + pace
        if fd in rl:
            chunk = os.read(fd, 4096)
            if chunk:
                got += chunk
                last = time.monotonic()
        if sent >= n and time.monotonic() - last > 1.0:
            break
        if time.monotonic() - t0 > 120:
            break
    secs = last - t0
    wrong = sum(1 for a, b in zip(pattern, got) if a != b)
    rate = len(got) / secs if secs > 0 else 0

    print(f"sent={sent} echoed={len(got)} wrong={wrong} seconds={secs:.3f} bytes_per_s={rate:.0f}")
    os.close(fd)


main()
