#!/bin/bash
# The nRF52840-DK's sleep: `core.rt.sleep_ms` with no debugger attached.
#
#   bash tests/sleep.sh                                       # builds only
#   NOVO_BENCH_DK=1366:1025:<serial> bash tests/sleep.sh      # and the bench
#
# The nRF52 stops the core's clock while the core sleeps in `wfi`, and
# SysTick counts that clock (nRF52840 Product Specification v1.11, CPU,
# SysTick: "The SysTick's clock will only tick when the CPU is running or
# when the system is in debug interface mode"). Before the family runtime
# kept the deadline of a sleep in RTC2 (orbit/bsp/nordic/blocks/
# nrf_rtc_sleep.nv), a program that slept ran only while a probe was
# attached: bugs/embedded-runtime/sleep-ms-does-not-wake-the-nrf52840-from-
# wfi-without-a-debugger.md. Every check here is made with no probe-rs
# running: the program is flashed and reset, the probe is let go, and
# the board is observed through the J-Link's virtual COM port, which the host
# reads with its own clock, and through its RAM once a probe attaches again.
#
#   1. the builds: tests/sleep_probe.nv with `--hci-uart=physical`, and
#      orbit/sensorhub;
#   2. the probe runs 60 s unattended. Its second task sleeps 1000 ms fifty
#      times and writes a byte to UARTE0 after each: the host counts the
#      bytes and times them (all 50, at 1000 ms within 1 % by the host's
#      clock). Its first task sleeps 500 ms and counts: the count read
#      afterwards is 115 or more. The second task notes RTC0's count at its
#      first and last wake, and the sleep is within 1 % of the 32768 counts
#      a second by that count;
#   3. sensorhub runs 45 s unattended and reaches cycle 10 or more (a
#      cycle is 2.66 s; before the change, 1);
#   4. tests/sleep_us_probe.nv runs unattended and writes the time of
#      twenty `core.rt.sleep_us(500)`, of fifty of 20 and of one of 1.2 s,
#      read from RTC0 on the crystal, to the COM port: the twenty take
#      10,000 to 13,000 us, the fifty 1,000 to 2,500 us, the long one
#      within 1 % of 1.2 s. The probe starts its sleeps 150 ms after
#      reset: `probe-rs reset` holds the core for about 32 ms from some
#      3.5 ms after the reset, a gap in every clock the core reads, and
#      a probe that sleeps inside it reads 32 ms too much on its first
#      figure (bugs/embedded-runtime/closed/sleep-us-500-takes-42-ms-for-
#      twenty-sleeps-on-the-nrf52840-dk-with-no-debugger.md).
#
# The DK's flash is read out before the first image is flashed and written
# back, and the board reset, when the script ends. The script holds the
# bench lock /tmp/novo-dk-<serial>.lock throughout.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
CHIP=nRF52840_xxAA
RUN_S="${NOVO_SLEEP_RUN_S:-60}"
HUB_S="${NOVO_SLEEP_HUB_S:-45}"
US_S="${NOVO_SLEEP_US_S:-6}"

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }
skip() { echo "  - $1"; }
finish() {
  echo "══════════════════════════════════════════"
  echo "  pass=$PASS fail=$FAIL"
  echo "══════════════════════════════════════════"
  [ "$FAIL" = "0" ]
  exit $?
}

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-nrf52840-dk — sleep_ms and sleep_us with no debugger attached"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm python3; do
  command -v "$tool" > /dev/null 2>&1 || { echo "  (skipped — $tool not installed)"; finish; }
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_sleep_XXXXXX")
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

# ── 1. the builds ──────────────────────────────────────────────────────────
echo ""
echo "1. the builds"
PROBE_ELF="$WORK/sleep_probe.elf"
HUB_ELF="$WORK/sensorhub.elf"
US_ELF="$WORK/sleep_us_probe.elf"
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk --hci-uart=physical --memory-report=none \
      -o "$US_ELF" "$HERE/sleep_us_probe.nv") > "$WORK/build_us.log" 2>&1 && [ -f "$US_ELF" ]; then
  pass "tests/sleep_us_probe.nv builds for nrf52840-dk"
else
  fail "tests/sleep_us_probe.nv does not build" "$(tail -8 "$WORK/build_us.log")"
  finish
fi
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk --hci-uart=physical --memory-report=none \
      -o "$PROBE_ELF" "$HERE/sleep_probe.nv") > "$WORK/build_probe.log" 2>&1 && [ -f "$PROBE_ELF" ]; then
  pass "tests/sleep_probe.nv builds for nrf52840-dk"
else
  fail "tests/sleep_probe.nv does not build" "$(tail -8 "$WORK/build_probe.log")"
  finish
fi
if (cd "$REPO/orbit/sensorhub" && "$NOVO" build --target=nrf52840-dk --memory-report=none \
      -o "$HUB_ELF" src/main.nv) > "$WORK/build_hub.log" 2>&1 && [ -f "$HUB_ELF" ]; then
  pass "orbit/sensorhub builds for nrf52840-dk"
else
  fail "orbit/sensorhub does not build" "$(tail -8 "$WORK/build_hub.log")"
  finish
fi
if grep -q "RTC2_IRQHandler" <<< "$(arm-none-eabi-nm "$PROBE_ELF" | grep ' T ')" \
   && grep -q ' T novo_chip_idle_start$' <<< "$(arm-none-eabi-nm "$PROBE_ELF")" \
   && grep -q ' T novo_chip_idle_stop$' <<< "$(arm-none-eabi-nm "$PROBE_ELF")"; then
  pass "the image holds the idle task's timer: RTC2's handler and the two functions the arch port calls"
else
  fail "the image lacks the idle task's timer" "$(arm-none-eabi-nm "$PROBE_ELF" | grep -i 'idle\|RTC2')"
fi

# ── the bench ──────────────────────────────────────────────────────────────
echo ""
echo "2. the probe, unattended"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1025:<serial>) to run sections 2 to 4"
  finish
fi
for tool in probe-rs flock; do
  command -v "$tool" > /dev/null 2>&1 || { fail "NOVO_BENCH_DK is set and $tool is not installed"; finish; }
done
SERIAL="${NOVO_BENCH_DK##*:}"
TTY="$(readlink -f "/dev/serial/by-id/usb-SEGGER_J-Link_${SERIAL}-if00")"
[ -c "$TTY" ] || { fail "no virtual COM port for J-Link $SERIAL"; finish; }

exec 9> "/tmp/novo-dk-${SERIAL}.lock"
flock 9

# The board's flash, before anything is written to it.
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" --output "$WORK/flash.bin" --format binary b8 0x0 1048576 \
     > "$WORK/save.log" 2>&1 && [ "$(stat -c %s "$WORK/flash.bin" 2>/dev/null || echo 0)" = 1048576 ]; then
  pass "1 MB read out of the DK before an image is flashed"
else
  fail "the DK's flash could not be read out" "$(tail -3 "$WORK/save.log")"
  rm -f "$WORK/flash.bin"
  finish
fi

# rd_at <address> <bytes>: a little-endian number out of the board's memory.
rd_at() {
  local try
  for try in 1 2 3; do
    rm -f "$WORK/rd.bin"
    probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$1" "$2" -o "$WORK/rd.bin" -f binary > /dev/null 2>&1
    [ "$(stat -c %s "$WORK/rd.bin" 2>/dev/null || echo 0)" = "$2" ] && break
    sleep 1
  done
  python3 -I -c "import sys; print(int.from_bytes(open(sys.argv[1],'rb').read(), 'little'))" "$WORK/rd.bin"
}

# rd <elf> <symbol> <bytes>: the same, at the address of a symbol.
rd() {
  rd_at "$(arm-none-eabi-nm "$1" | awk -v n="$2" '$3 == n {print "0x" $1}')" "$3"
}

# flash_and_let_go <elf>: flash, reset, and leave nothing attached.
flash_and_let_go() {
  probe-rs download --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$1" > "$WORK/dl.log" 2>&1 \
    || { fail "the flash failed" "$(tail -4 "$WORK/dl.log")"; return 1; }
  probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1
}

if flash_and_let_go "$PROBE_ELF"; then
  line=$(python3 -I "$HERE/sleep_host.py" "$TTY" "$RUN_S")
  echo "    host: $line"
  bytes=$(sed -n 's/.*bytes=\([0-9]*\).*/\1/p' <<< "$line")
  mean=$(sed -n 's/.*mean_interval=\([0-9.]*\).*/\1/p' <<< "$line")
  if [ "${bytes:-0}" = 50 ]; then
    pass "all 50 bytes of 'S' reached the host, one for each sleep_ms(1000), with no probe attached"
  else
    fail "${bytes:-0} bytes of 'S' reached the host in $RUN_S s, not 50" "$line"
  fi
  if python3 -I -c "import sys; sys.exit(0 if 0.99 <= float(sys.argv[1]) <= 1.01 else 1)" "${mean:-0}"; then
    pass "the bytes come ${mean} s apart by the host's clock, within 1 % of sleep_ms(1000)"
  else
    fail "the bytes come ${mean:-no} s apart by the host's clock, not 0.99 to 1.01"
  fi
  blinks=$(rd "$PROBE_ELF" blinks 8); seconds=$(rd "$PROBE_ELF" seconds 8)
  rfirst=$(rd_at 0x4000B544 4); rlast=$(rd_at 0x4000B548 4)
  echo "    RAM once a probe attaches: blinks=$blinks seconds=$seconds rtc_first=$rfirst rtc_last=$rlast"
  if [ "$blinks" -ge $((2 * RUN_S - 5)) ]; then
    pass "the 500 ms task woke $blinks times in $RUN_S s"
  else
    fail "the 500 ms task woke $blinks times in $RUN_S s, not $((2 * RUN_S - 5)) or more"
  fi
  if [ "$seconds" = 50 ] && python3 -I -c "
import sys
first, last, n = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
counts = (last - first) % (1 << 24)
per = counts / (n - 1) / 32768.0
print('    RTC0: %d counts over %d sleeps, %.5f s each' % (counts, n - 1, per))
sys.exit(0 if 0.99 <= per <= 1.01 else 1)" "$rfirst" "$rlast" "$seconds"; then
    pass "sleep_ms(1000) is within 1 % of 1 s by RTC0's count of the 32.768 kHz crystal"
  else
    fail "sleep_ms(1000) is not within 1 % of 1 s by RTC0's count (first $rfirst, last $rlast, $seconds wakes)"
  fi
fi

echo ""
echo "3. sensorhub, unattended"
if flash_and_let_go "$HUB_ELF"; then
  sleep "$HUB_S"
  cycle=$(rd "$HUB_ELF" cycle 8)
  if [ "$cycle" -ge 10 ]; then
    pass "after $HUB_S s with no probe attached sensorhub is at cycle $cycle"
  else
    fail "after $HUB_S s with no probe attached sensorhub is at cycle $cycle, not 10 or more"
  fi
fi

echo ""
echo "4. sleep_us, unattended"
if flash_and_let_go "$US_ELF"; then
  # The last line is dropped: it may be cut short.
  text=$(python3 -I "$HERE/uart_text.py" "$TTY" "$US_S" | sed '$d')
  r=$(sed -n 's/^R=\([0-9]*\)$/\1/p' <<< "$text" | tail -1)
  s=$(sed -n 's/^S=\([0-9]*\)$/\1/p' <<< "$text" | tail -1)
  l=$(sed -n 's/^L=\([0-9]*\)$/\1/p' <<< "$text" | tail -1)
  echo "    host: twenty 500 us sleeps ${r:-none} us, fifty 20 us sleeps ${s:-none} us, one 1.2 s sleep ${l:-none} us (RTC0)"
  if [ -n "$r" ] && [ "$r" -ge 10000 ] && [ "$r" -le 13000 ]; then
    pass "twenty sleep_us(500) take $r us by RTC0, 10,000 to 13,000, with no probe attached"
  else
    fail "twenty sleep_us(500) take ${r:-no figure} us by RTC0, not 10,000 to 13,000" "$text"
  fi
  if [ -n "$s" ] && [ "$s" -ge 1000 ] && [ "$s" -le 2500 ]; then
    pass "fifty sleep_us(20) take $s us by RTC0, 1,000 to 2,500"
  else
    fail "fifty sleep_us(20) take ${s:-no figure} us by RTC0, not 1,000 to 2,500"
  fi
  if [ -n "$l" ] && [ "$l" -ge 1188000 ] && [ "$l" -le 1212000 ]; then
    pass "sleep_us(1200000) takes $l us by RTC0, within 1 % of 1.2 s"
  else
    fail "sleep_us(1200000) takes ${l:-no figure} us by RTC0, not within 1 % of 1.2 s"
  fi
fi

finish
