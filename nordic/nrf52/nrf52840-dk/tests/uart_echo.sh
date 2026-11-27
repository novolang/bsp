#!/bin/bash
# The nRF52840-DK's UART echo probe: bytes per second echoed with the core
# in `wfi` between bytes, against a polling read, and the core's awake time
# per byte in the interrupt form.
#
#   NOVO_BENCH_DK=1366:1025:<serial> bash tests/uart_echo.sh
#
# NOVO_BENCH_DK is the DK's J-Link as `probe-rs list` prints it.
#
# The DK's J-Link carries a virtual COM port on UARTE0 (P0.06 TXD, P0.08
# RXD, P0.05 RTS, P0.07 CTS). The probe is flashed with
# `--hci-uart=physical`, which gives the program UARTE0 with hardware flow
# control, and the host sends a burst of 20,000 bytes on the port and reads
# the echo (tests/uart_echo_host.py). A sixth run sends 1,000 bytes one
# every 2 ms, the pace of a person at a terminal's key repeat, so that the
# core has time to sleep between bytes.
#
#   tests/uart_echo_wfi.nv   a task arms `hal.uart.rx_arm`, parks on the
#                            Future, and the core halts in `wfi` until the
#                            receive interrupt resolves it
#   tests/uart_echo_poll.nv  a loop on `hal.uart.try_read_byte` that never
#                            gives the core up
#   tests/uart_echo_pollt.nv the same loop as a task under `core.rt.run`,
#                            which tells the cost of the scheduler's
#                            preemption tick from the cost of the interrupt
#                            path
#
# Each at 115200 baud and at 1 Mbaud. The interrupt form is built with a
# copy of the toolchain whose scheduler reads the board's 1 MHz uptime
# clock (TIMER1) when it hands the core to the idle task and when it takes
# it back (orbit/sensorhub/tests/awake_patch.py, the same counters the
# sensorhub probe reads), and the script reads them over SWD before and
# after each run: the time from a wake to the next hand-over to idle is
# awake time, the time from a hand-over to a wake is asleep time. The
# polling forms never idle, so their awake share is the whole run by
# construction. The interrupt form keeps one Future for the whole run, and
# the script reads the heap counter before and after each burst: a byte
# that allocated would move it. It reads the driver's count of handler
# entries (`rx_irq_count`) the same way and requires one entry for each
# byte within 5 per cent, as section 5c of the nRF54LM20 DK's tests/run.sh
# does for its UARTE30.
#
# The DK's flash is read out before the first probe is flashed and written
# back, and the board reset, when the script ends. The script holds the
# bench lock /tmp/novo-dk-<serial>.lock throughout.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
CHIP=nRF52840_xxAA
BYTES="${NOVO_UART_ECHO_BYTES:-20000}"
# The least rate the interrupt form must reach back to back at 1 Mbaud, in
# bytes a second. The form with a Future made for each byte, and a second
# interrupt entry for each byte, reached 21,500 on this board; the form of
# today reaches 29,800.
FLOOR_1M="${NOVO_UART_ECHO_FLOOR_1M:-26000}"

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }
finish() {
  echo "══════════════════════════════════════════"
  echo "  pass=$PASS fail=$FAIL"
  echo "══════════════════════════════════════════"
  [ "$FAIL" = "0" ]
  exit $?
}

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-nrf52840-dk — UART echo, wfi against polling"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  echo "  - NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1025:<serial>)"
  exit 0
fi
for tool in probe-rs arm-none-eabi-nm python3 flock; do
  command -v "$tool" > /dev/null 2>&1 || { echo "ERROR: $tool is not installed" >&2; exit 1; }
done
SERIAL="${NOVO_BENCH_DK##*:}"
TTY="$(readlink -f "/dev/serial/by-id/usb-SEGGER_J-Link_${SERIAL}-if00")"
[ -c "$TTY" ] || { echo "ERROR: no virtual COM port for J-Link $SERIAL" >&2; exit 1; }

exec 9> "/tmp/novo-dk-${SERIAL}.lock"
flock 9

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_uart_echo_XXXXXX")
restore() {
  if [ -s "$WORK/flash.bin" ]; then
    probe-rs download --chip "$CHIP" --probe "$NOVO_BENCH_DK" --binary-format bin \
      --base-address 0x0 --restore-unwritten "$WORK/flash.bin" > "$WORK/restore.log" 2>&1 || \
      echo "  (the flash could not be written back: see $WORK/restore.log)"
    probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap restore EXIT

# ── the toolchain copy with the idle counters ──────────────────────────────
TC="$WORK/tc"
mkdir -p "$TC"
cp -a --reflink=auto "$REPO/bin" "$TC/bin"
# The compiler finds the board catalogue in the directory above its own
# (it looks for orbit/ beside SPEC.md), so the copy points at the checkout's.
ln -s "$REPO/orbit" "$TC/orbit"
ln -s "$REPO/SPEC.md" "$TC/SPEC.md"
ln -s "$REPO/CODING-GUIDELINES.md" "$TC/CODING-GUIDELINES.md"
if ! python3 "$REPO/orbit/sensorhub/tests/awake_patch.py" "$TC/bin" > "$WORK/patch.log" 2>&1; then
  fail "the scheduler could not be patched" "$(cat "$WORK/patch.log")"
  finish
fi

# ── the board's flash, before anything is written to it ────────────────────
echo ""
echo "1. the DK's flash is read out"
probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" --output "$WORK/flash.bin" --format binary b8 0x0 1048576 \
  > "$WORK/save.log" 2>&1
if [ "$(stat -c %s "$WORK/flash.bin" 2>/dev/null || echo 0)" = 1048576 ]; then
  pass "1 MB read out of the DK before the probe is flashed"
else
  fail "the DK's flash could not be read out" "$(tail -3 "$WORK/save.log")"
  rm -f "$WORK/flash.bin"
  finish
fi

# rd <elf> <symbol> <bytes>: a little-endian number out of the board's RAM.
rd() {
  local addr
  addr=$(arm-none-eabi-nm "$1" | awk -v n="$2" '$3 == n {print "0x" $1}')
  local try
  for try in 1 2 3; do
    rm -f "$WORK/rd.bin"
    probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$3" -o "$WORK/rd.bin" -f binary > /dev/null 2>&1
    [ "$(stat -c %s "$WORK/rd.bin" 2>/dev/null || echo 0)" = "$3" ] && break
    sleep 1
  done
  python3 -c "import sys; print(int.from_bytes(open('$WORK/rd.bin','rb').read(), 'little'))"
}

# build_flash <form> <baud>: the image for that form and rate, on the board.
build_flash() {
  local form="$1" baud="$2" nv src
  src="$WORK/uart_echo_${form}_${baud}.nv"
  ELF="$WORK/${form}_${baud}.elf"
  [ -f "$ELF" ] || {
    sed "s/^const BAUD = .*/const BAUD = $baud/" "$HERE/uart_echo_${form}.nv" > "$src"
    if [ "$form" = "wfi" ]; then nv="$TC/bin/novo"; else nv="$NOVO"; fi
    (cd "$WORK" && "$nv" build --target=nrf52840-dk --hci-uart=physical --memory-report=none -o "$ELF" "$src") \
      > "$WORK/build_${form}_${baud}.log" 2>&1 || { fail "uart_echo_${form} at $baud: the build failed" "$(tail -8 "$WORK/build_${form}_${baud}.log")"; return 1; }
  }
  probe-rs download --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" > "$WORK/dl.log" 2>&1 \
    || { fail "uart_echo_${form} at $baud: the flash failed" "$(tail -4 "$WORK/dl.log")"; return 1; }
  probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1
  sleep 1
}

# The runs: form, baud, bytes, pace in milliseconds between bytes (0 is as
# fast as the port takes them).
RUNS="wfi:115200:$BYTES:0 poll:115200:$BYTES:0 pollt:115200:$BYTES:0 wfi:1000000:$BYTES:0 poll:1000000:$BYTES:0 pollt:1000000:$BYTES:0 wfi:115200:1000:2 poll:115200:1000:2"

echo ""
echo "2. the bursts and the paced stream"
printf '  %-5s %-8s %-6s %7s %7s %5s %10s %13s %10s %13s\n' form baud pace_ms sent echoed wrong bytes_per_s awake_us/byte wakes/byte awake_pct
for run in $RUNS; do
  IFS=: read -r form baud n pace <<< "$run"
  build_flash "$form" "$baud" || continue
  if [ "$form" = "wfi" ]; then
    a0=$(rd "$ELF" novo_probe_awake_us 8); s0=$(rd "$ELF" novo_probe_asleep_us 8); w0=$(rd "$ELF" novo_probe_wakes 4)
    h0=$(rd "$ELF" novo_rt_bytes_alloced 4)
    e0=$(rd "$ELF" rx_irqs 4)
  fi
  line=$(python3 "$HERE/uart_echo_host.py" "$TTY" "$baud" "$n" $([ "$pace" != 0 ] && echo "$pace"))
  if [ "$form" = "wfi" ]; then
    a1=$(rd "$ELF" novo_probe_awake_us 8); s1=$(rd "$ELF" novo_probe_asleep_us 8); w1=$(rd "$ELF" novo_probe_wakes 4)
    h1=$(rd "$ELF" novo_rt_bytes_alloced 4)
    e1=$(rd "$ELF" rx_irqs 4)
    awake=$(awk -v a0="$a0" -v a1="$a1" -v n="$n" 'BEGIN{printf "%.2f", (a1 - a0) / n}')
    wakes=$(awk -v w0="$w0" -v w1="$w1" -v n="$n" 'BEGIN{printf "%.3f", (w1 - w0) / n}')
    secs=$(sed -n 's/.*seconds=\([0-9.]*\).*/\1/p' <<< "$line")
    span=$(awk -v a0="$a0" -v a1="$a1" -v t="$secs" 'BEGIN{ if (t > 0) printf "%.1f", 100 * (a1 - a0) / (t * 1000000); else print "-" }')
    echo "    counters: awake_us $a0 -> $a1, asleep_us $s0 -> $s1, wakes $w0 -> $w1"
  else
    awake="all"; wakes="-"; span="-"; h0=""; h1=""
  fi
  sent=$(sed -n 's/.*sent=\([0-9]*\).*/\1/p' <<< "$line"); echoed=$(sed -n 's/.*echoed=\([0-9]*\).*/\1/p' <<< "$line")
  wrong=$(sed -n 's/.*wrong=\([0-9]*\).*/\1/p' <<< "$line"); bps=$(sed -n 's/.*bytes_per_s=\([0-9]*\).*/\1/p' <<< "$line")
  printf '  %-5s %-8s %-6s %7s %7s %5s %10s %13s %10s %13s\n' "$form" "$baud" "$pace" "$sent" "$echoed" "$wrong" "$bps" "$awake" "$wakes" "$span"
  if [ "$echoed" = "$n" ] && [ "$wrong" = "0" ]; then
    pass "$form at $baud baud, pace $pace ms: all $n bytes echoed${bps:+ at $bps bytes/s}"
  else
    fail "$form at $baud baud, pace $pace ms: ${echoed:-none} of $n bytes echoed, $wrong wrong" "$line"
  fi
  if [ "$form" = "wfi" ]; then
    if [ "$h0" = "$h1" ]; then
      pass "wfi at $baud baud, pace $pace ms: no heap bytes allocated over $n bytes ($h0 before and after)"
    else
      fail "wfi at $baud baud, pace $pace ms: the heap grew from $h0 to $h1 bytes allocated over $n bytes"
    fi
    # The entries of the UARTE0 handler over the run, read from the driver's
    # counter (`hal.uart.rx_irq_count`, the variable rx_irqs): it counts
    # every entry, so a byte that pends the handler twice shows as two.
    entries=$((e1 - e0))
    echo "    entries of the UARTE0 handler: $e0 -> $e1, $entries for $n bytes, $((entries * 20000 / n)) per 20,000 bytes"
    if [ "$entries" -ge "$n" ] && [ "$entries" -le $((n + n / 20)) ]; then
      pass "wfi at $baud baud, pace $pace ms: $entries entries of the handler for $n bytes ($((entries * 20000 / n)) per 20,000 bytes), one for each byte"
    else
      fail "wfi at $baud baud, pace $pace ms: $entries entries of the handler for $n bytes, wanted $n to $((n + n / 20))"
    fi
    if [ "$baud" = 1000000 ] && [ "$pace" = 0 ]; then
      if [ "${bps:-0}" -ge "$FLOOR_1M" ]; then
        pass "wfi at 1000000 baud back to back: $bps bytes/s, not below $FLOOR_1M"
      else
        fail "wfi at 1000000 baud back to back: ${bps:-0} bytes/s, below $FLOOR_1M"
      fi
    fi
  fi
done

finish
