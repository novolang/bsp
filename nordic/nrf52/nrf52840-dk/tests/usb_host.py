#!/usr/bin/env python3
"""The host's side of tests/usb.sh: the nRF52840-DK's USB device, 1915:520F.

    usb_host.py find       prints the device's bus, address and strings
    usb_host.py exercise   the standard requests and the echo, through usbfs

`find` reads /sys/bus/usb/devices and prints `found <bus> <address>
<manufacturer>|<product>`, or `none`, exiting 1.

`exercise` opens the device's usbfs node, which needs write access to
it (the board's udev rules grant it: `novo udev --all --install`).  It
takes interface 0 from Linux's btusb driver, claims it, and sends
control requests the probe's device answers: GET_STATUS of the device
and of the interface, GET_CONFIGURATION, GET_INTERFACE, SET_INTERFACE,
CLEAR_FEATURE and SET_FEATURE, the device and configuration
descriptors, and three that are stalled (a string the device does not
have, a vendor request, and an HCI command longer than 64 bytes).  Then
it writes a line to endpoint 2 OUT and reads endpoint 2 IN, where the
probe sends it back.  The probe next writes a packet to endpoint 2 IN
that nothing reads, and gives it up after at least one second (the
bound counts the board's delays between two reads, and the reads take
time of their own); 2.5 seconds after the echo, the script reads
endpoint 2 IN once more, expects no packet, and writes a second line to
endpoint 2 OUT, which lets the probe go on.  One line per result: `ok <what>` or
`bad <what>: <why>`.  Exits 0 when every result is `ok`, 1 when one is
not, 3 when the node cannot be opened.
"""

import ctypes
import errno
import fcntl
import os
import struct
import sys
import time

VID, PID = "1915", "520f"
LINE = b"novo usb echo\n"
DONE = b"done\n"


def ioc(direction, nr, size):
    return (direction << 30) | (size << 16) | (ord("U") << 8) | nr


USBDEVFS_CONTROL = ioc(3, 0, 24)
USBDEVFS_BULK = ioc(3, 2, 24)
USBDEVFS_CLAIMINTERFACE = ioc(2, 15, 4)
USBDEVFS_RELEASEINTERFACE = ioc(2, 16, 4)
USBDEVFS_IOCTL = ioc(3, 18, 16)
USBDEVFS_DISCONNECT = ioc(0, 22, 0)
USBDEVFS_CONNECT = ioc(0, 23, 0)


def find():
    root = "/sys/bus/usb/devices"
    for name in sorted(os.listdir(root)):
        d = os.path.join(root, name)

        def attr(a):
            try:
                return open(os.path.join(d, a)).read().strip()
            except OSError:
                return ""
        if attr("idVendor") == VID and attr("idProduct") == PID:
            return (int(attr("busnum")), int(attr("devnum")),
                    attr("manufacturer"), attr("product"))
    return None


def control(fd, req_type, req, value, index, length, data=b"", timeout=1000):
    """The bytes a control transfer answered, or ("error", errno)."""
    buf = ctypes.create_string_buffer(bytes(data) if data else max(length, 1))
    arg = bytearray(struct.pack("=BBHHHI4xQ", req_type, req, value, index,
                                length, timeout, ctypes.addressof(buf)))
    try:
        n = fcntl.ioctl(fd, USBDEVFS_CONTROL, arg, True)
    except OSError as e:
        return ("error", e.errno)
    return buf.raw[:n]


def bulk(fd, ep, data=b"", length=0, timeout=2000):
    """The bytes an IN transfer answered, the count an OUT transfer
    sent, or ("error", errno)."""
    buf = ctypes.create_string_buffer(bytes(data) if data else max(length, 1))
    n_in = len(data) if data else length
    arg = bytearray(struct.pack("=III4xQ", ep, n_in, timeout,
                                ctypes.addressof(buf)))
    try:
        n = fcntl.ioctl(fd, USBDEVFS_BULK, arg, True)
    except OSError as e:
        return ("error", e.errno)
    return buf.raw[:n] if ep & 0x80 else n


def exercise():
    dev = find()
    if dev is None:
        print("bad find: no 1915:520F on the bus")
        return 1
    path = "/dev/bus/usb/%03d/%03d" % (dev[0], dev[1])
    try:
        fd = os.open(path, os.O_RDWR)
    except OSError as e:
        print("bad open: %s: %s; the board's udev rules grant access "
              "(novo udev --all --install)" % (path, e.strerror))
        return 3
    bad = 0

    def check(what, got, want):
        nonlocal bad
        if got == want:
            print("ok " + what)
        else:
            print("bad %s: %r, not %r" % (what, got, want))
            bad += 1

    # btusb holds interface 0; take it.  ENODATA means no driver had it.
    arg = bytearray(struct.pack("=ii8x", 0, USBDEVFS_DISCONNECT))
    try:
        fcntl.ioctl(fd, USBDEVFS_IOCTL, arg, True)
    except OSError as e:
        if e.errno != errno.ENODATA:
            print("bad disconnect btusb: " + e.strerror)
            bad += 1
    try:
        fcntl.ioctl(fd, USBDEVFS_CLAIMINTERFACE, struct.pack("=I", 0))
        print("ok claim interface 0")
    except OSError as e:
        print("bad claim interface 0: " + e.strerror)
        return 1

    check("GET_STATUS of the device: self-powered",
          control(fd, 0x80, 0x00, 0, 0, 2), b"\x01\x00")
    check("GET_STATUS of interface 0: 0",
          control(fd, 0x81, 0x00, 0, 0, 2), b"\x00\x00")
    check("GET_CONFIGURATION: 1", control(fd, 0x80, 0x08, 0, 0, 1), b"\x01")
    check("GET_INTERFACE: 0", control(fd, 0x81, 0x0A, 0, 0, 1), b"\x00")
    check("SET_INTERFACE(0) acknowledged",
          control(fd, 0x01, 0x0B, 0, 0, 0), b"")
    check("CLEAR_FEATURE(ENDPOINT_HALT) on 0x81 acknowledged",
          control(fd, 0x02, 0x01, 0, 0x81, 0), b"")
    check("SET_FEATURE(DEVICE_REMOTE_WAKEUP) acknowledged",
          control(fd, 0x00, 0x03, 1, 0, 0), b"")
    dd = control(fd, 0x80, 0x06, 0x0100, 0, 18)
    check("the device descriptor: 18 bytes, 1915:520F, class E0/01/01",
          (len(dd), dd[8:12], dd[4:7]) if isinstance(dd, bytes) else dd,
          (18, b"\x15\x19\x0f\x52", b"\xe0\x01\x01"))
    cd = control(fd, 0x80, 0x06, 0x0200, 0, 255)
    check("the configuration descriptor: 39 bytes, three endpoints 0x81, 0x02, 0x82",
          (len(cd), cd[13], cd[20], cd[27], cd[34]) if isinstance(cd, bytes) else cd,
          (39, 3, 0x81, 0x02, 0x82))
    check("string 3, which the device does not have, is stalled",
          control(fd, 0x80, 0x06, 0x0303, 0x0409, 255), ("error", errno.EPIPE))
    check("a vendor request is stalled",
          control(fd, 0xC0, 0x01, 0, 0, 4), ("error", errno.EPIPE))
    check("an HCI command of 65 bytes is stalled",
          control(fd, 0x21, 0x00, 0, 0, 65, bytes(65)), ("error", errno.EPIPE))

    check("the line goes out on endpoint 2 OUT",
          bulk(fd, 0x02, data=LINE), len(LINE))
    check("and comes back on endpoint 2 IN",
          bulk(fd, 0x82, length=64), LINE)
    # The probe's untaken packet is withdrawn at least a second after the
    # echo.
    time.sleep(2.5)
    check("the packet the host did not take within a second is withdrawn",
          bulk(fd, 0x82, length=64, timeout=300), ("error", errno.ETIMEDOUT))
    check("the second line goes out on endpoint 2 OUT",
          bulk(fd, 0x02, data=DONE), len(DONE))

    try:
        fcntl.ioctl(fd, USBDEVFS_RELEASEINTERFACE, struct.pack("=I", 0))
    except OSError:
        pass
    os.close(fd)
    return 1 if bad else 0


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "find":
        dev = find()
        if dev is None:
            print("none")
            return 1
        print("found %d %d %s|%s" % dev)
        return 0
    if len(sys.argv) == 2 and sys.argv[1] == "exercise":
        return exercise()
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
