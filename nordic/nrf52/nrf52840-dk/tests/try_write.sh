#!/bin/bash
# The nRF52840-DK's `hal.uart.try_write_byte` and `try_write_buf`: 256 bytes offered to the call, and a packet of 259 octets handed over whole, arrive in order, and the call answers -1 while a byte
# or the packet is in the transmitter.
#
#   NOVO_BENCH_DK=1366:1024:<serial> bash tests/try_write.sh
#
# NOVO_BENCH_DK is the DK's J-Link as `probe-rs list` prints it.  The probe (tests/uart_try_write.nv) is built with `--hci-uart=physical`,
# flashed, and started with a reset while the host has the port open; the host reads the banner, 256 bytes, the packet and the line of counts
# (tests/uart_try_write_host.py).  The script holds the bench lock /tmp/novo-dk-<serial>.lock.  It leaves the probe on the board.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
CHIP=nRF52840_xxAA

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-nrf52840-dk — hal.uart.try_write_byte"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  echo "  - NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1024:<serial>)"
  exit 0
fi
SERIAL="${NOVO_BENCH_DK##*:}"
TTY="$(readlink -f "/dev/serial/by-id/usb-SEGGER_J-Link_${SERIAL}-if00")"
[ -c "$TTY" ] || { echo "ERROR: no virtual COM port for J-Link $SERIAL" >&2; exit 1; }
exec 9> "/tmp/novo-dk-${SERIAL}.lock"
flock 9

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_try_write_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

if "$NOVO" build --target=nrf52840-dk --hci-uart=physical -o "$WORK/probe.elf" "$HERE/uart_try_write.nv" > "$WORK/build.log" 2>&1; then
  pass "the probe builds"
else
  fail "the probe does not build" "$(tail -5 "$WORK/build.log")"
  exit 1
fi
if probe-rs download --verify --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$WORK/probe.elf" > "$WORK/flash.log" 2>&1; then
  pass "the probe is flashed"
else
  fail "the probe could not be flashed" "$(tail -3 "$WORK/flash.log")"
  exit 1
fi
out=$(python3 -I "$HERE/uart_try_write_host.py" "$TTY" "$CHIP" "$NOVO_BENCH_DK" 2>&1); rc=$?
echo "$out" | sed 's/^/    /'
if [ "$rc" = 0 ]; then
  pass "256 bytes arrive whole and in order, and the call answered -1 while a byte was in the transmitter"
else
  fail "the bytes did not arrive as sent"
fi
echo "══════════════════════════════════════════"
echo "  pass=$PASS fail=$FAIL"
echo "══════════════════════════════════════════"
[ "$FAIL" = "0" ]
