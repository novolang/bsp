#!/bin/bash
# orbit/bsp/nordic/nrf54/nrf54lm20-dk/tests/run.sh — the nRF54LM20 DK:
# the board's probes built, and run on the board.
#
# Without a board the suite checks:
#
#   1. the board's probes build (board_hal_probe, uart_echo, uart_echo_irq,
#      uart_try_write, radio_tx, radio_rx), the blink example and the blink-through-the-traits
#      example build, the image keeps SystemInit and the RTT block, and
#      the Controller's HCI over UART image (orbit/ble/rig) builds;
#   2. the chip package matches a fresh import of its SVD (skipped when the SVD
#      is not cached).
#
# With NOVO_BENCH_NRF54 naming the DK's J-Link (1366:1068:<serial>) it
# also runs on the board, flashing with `probe-rs download` and starting
# each image with a pin reset (`nrfutil device reset`), and checks:
#
#   3. the chip on the bench is an nRF54LM20A with 2036 KB of RRAM, and the
#      debug port is still open after a pin reset;
#   4. board_hal_probe's results: the pin levels port 1 drives, button 1
#      through each pull, the pins the ports lack, the GRTC clock against
#      the core's cycle counter and against the 32 MHz crystal (TIMER10),
#      the RRAM block device through hal.block,
#      and what SystemInit wrote;
#   5. uart_echo: a string sent to VCOM0 comes back; uart_try_write: 256 bytes offered to `hal.uart.try_write_byte`
#      arrive whole and in order; uart_echo_irq: 20,000 bytes sent back to
#      back at 115,200 and at 1,000,000 baud all come back, and the UARTE30
#      handler is entered once for each byte (`hal.uart.rx_irq_count`);
#   6. radio_tx: the packet is on air: when `bluetoothctl` and a host
#      controller are present, a scan lists EF:54:01:C0:DE:51 with the
#      name NOVO-C0; the timing the probe measured is within the bounds
#      the datasheet and the Zephyr Link Layer give;
#   7. radio_rx: the probe counts the packets whose CRC matched, and when
#      the host controller can advertise, the host's advertisement, a
#      known packet with the name HOSTRX, is among them;
#   8. the Controller's HCI over UART: a Host on the PC drives the image
#      through VCOM0 (orbit/ble/autopts/controller/hci_nrf54_check.py,
#      which needs pyserial and cryptography in the Python the
#      environment variable NOVO_BENCH_PYTHON names).
#
# The last image left on the board is blink.
#
# One probe-rs runs at a time on the DK's probe.  probe-rs at times
# prints nothing while other probes on the same hub are busy, so a run
# that printed nothing is run again, up to four times.
#
# Needs the arm-none-eabi binutils; the bench needs probe-rs and nrfutil.
# The compiler is $NOVO, or bin/novo in the repository this package sits
# in.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_NRF54

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
CHIP=nRF54LM20A
NRFUTIL="${NRFUTIL:-$HOME/.nrfutil/bin/nrfutil}"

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
echo "  bsp-nrf54lm20-dk — the probes, built and on the DK"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_nrf54lm20_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# ── 1. the builds ──────────────────────────────────────────────────────────
echo ""
echo "1. the builds"
build() {
  # build <name> <source> [flags]: the image is $WORK/<name>.elf
  local name="$1" src="$2"; shift 2
  (cd "$WORK" && "$NOVO" build --target=nrf54lm20-dk --memory-report=none "$@" \
     -o "$WORK/$name.elf" "$src") > "$WORK/$name.log" 2>&1 && [ -f "$WORK/$name.elf" ]
}
for probe in board_hal_probe uart_echo uart_echo_irq uart_try_write radio_tx radio_rx; do
  flags=""
  [ "$probe" = uart_echo ] && flags="--hci-uart=physical"
  [ "$probe" = uart_echo_irq ] && flags="--hci-uart=physical"
  [ "$probe" = uart_try_write ] && flags="--hci-uart=physical"
  if build "$probe" "$HERE/$probe.nv" $flags; then
    pass "$probe builds for nrf54lm20-dk"
  else
    fail "$probe does not build" "$(grep -E 'error' "$WORK/$probe.log" | head -4)"
  fi
done
if build blink "$REPO/examples/intro/blink.nv"; then
  pass "examples/intro/blink.nv builds"
else
  fail "examples/intro/blink.nv does not build" "$(tail -4 "$WORK/blink.log")"
fi
if build blink_via_traits "$REPO/examples/hal/blink_via_traits.nv"; then
  pass "examples/hal/blink_via_traits.nv builds"
else
  fail "examples/hal/blink_via_traits.nv does not build" "$(tail -4 "$WORK/blink_via_traits.log")"
fi
if (cd "$REPO/orbit/ble" && "$NOVO" build --target=nrf54lm20-dk --hci-uart=physical --memory-report=none \
      -o "$WORK/hci_nrf54.elf" rig/hci_uart_main.nv) > "$WORK/hci_nrf54.log" 2>&1 && [ -f "$WORK/hci_nrf54.elf" ]; then
  pass "orbit/ble/rig/hci_uart_main.nv builds for nrf54lm20-dk"
else
  fail "orbit/ble/rig/hci_uart_main.nv does not build" "$(grep -E 'error' "$WORK/hci_nrf54.log" | head -4)"
fi
syms=$(arm-none-eabi-nm "$WORK/board_hal_probe.elf" 2>/dev/null)
if grep -q ' T SystemInit$' <<< "$syms" && grep -q ' _SEGGER_RTT$' <<< "$syms"; then
  pass "the probe's image carries SystemInit and the RTT block"
else
  fail "the probe's image lacks SystemInit or the RTT block"
fi

# ── 2. the import ──────────────────────────────────────────────────────────
echo ""
echo "2. the chip package against a fresh import"
chip_name=$(sed -n 's/^chip *= *"\(.*\)".*/\1/p' "$PKG/novo.toml" | head -1)
CHIP_PKG="$PKG/../chips/$chip_name"
svd=$(sed -n 's|^// bsp-import: svd=\([^ ]*\) .*|\1|p' "$CHIP_PKG/src/chip.nv")
cache="${NOVO_SVD_CACHE:-$HOME/.novo/cache/svd}"
if [ -f "$cache/$svd" ]; then
  if c=$("$NOVO" bsp import --check "$CHIP_PKG" 2>&1) \
     && grep -q "diff: 0 lines added, 0 removed" <<< "$c"; then
    pass "the chip package matches a fresh import of $svd"
  else
    fail "the chip package differs from a fresh import of $svd" "$c"
  fi
else
  skip "$svd is not in the SVD cache; bash scripts/fetch-svd.sh $svd fetches it"
fi

# ── 3. the chip on the bench ───────────────────────────────────────────────
echo ""
echo "3. the chip on the bench"
if [ -z "${NOVO_BENCH_NRF54:-}" ]; then
  skip "NOVO_BENCH_NRF54 is unset; set it to the DK's J-Link (1366:1068:<serial>) to run sections 3 to 7"
  finish
fi
for tool in probe-rs "$NRFUTIL"; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    fail "NOVO_BENCH_NRF54 is set and $tool is not installed"
    finish
  fi
done
SERIAL="${NOVO_BENCH_NRF54##*:}"
COM="/dev/serial/by-id/usb-SEGGER_J-Link_${SERIAL}-if00"

wait_probe() {
  while grep -qF -- "$NOVO_BENCH_NRF54" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
# probe_read <args>: probe-rs read, run again when it fails.
probe_read() {
  local try
  for try in 1 2 3 4; do
    wait_probe
    timeout 20 probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" "$@" 2> /dev/null && return 0
    sleep 2
  done
  return 1
}
# boot <elf>: flash the image, read it back, and start it with a pin
# reset.  Without the read-back a download left the RRAM different from
# the image in 3 of 10 downloads of a 56 KB image.  A run of
# `probe-rs run` after an image of another layout faulted the core on
# about half of the starts, where a pin reset after the download did not.
# workaround(nrf54lm20-dk-core-faults-on-some-starts) --disable-double-buffering:
# probe-rs issue 3775, double-buffered writes through a J-Link leave one or
# two words of the image wrong on this chip.
boot() {
  local try
  for try in 1 2 3 4; do
    wait_probe
    if timeout 90 probe-rs download --verify --disable-double-buffering --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" "$1" > "$WORK/download.log" 2>&1 \
       && "$NRFUTIL" device reset --serial-number "$SERIAL" --reset-kind RESET_PIN > "$WORK/reset.log" 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}
# watch <seconds> <log> <elf>: attach to the running image and keep its RTT
# output for that long.
watch_rtt() {
  wait_probe
  timeout "$1" probe-rs attach --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" "$3" > "$2" 2>&1
  true
}
# start_and_watch <elf> <seconds> <log> <marker>: flash and start the image,
# attach, and keep what it prints.  A start whose log lacks <marker> is
# counted in LOST and made again, up to four times: in the bench sessions
# a start of these images faulted the core now and then (a fault in the
# heap or in the RTT writer, with no write of the program's own near it),
# the cause is not established, and a fresh start was clean.
LOST=0
start_and_watch() {
  local try
  for try in 1 2 3 4; do
    if boot "$1"; then
      watch_rtt "$2" "$3" "$1"
      grep -aq -- "$4" "$3" && return 0
    fi
    LOST=$((LOST + 1))
  done
  return 1
}
# value <label> <log>: the number after label= in the last line that has it.
value() {
  sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$2" | tr -d '\r' \
    | grep -a "^$1=" | tail -1 | sed "s/^$1=//"
}

part=$(probe_read b32 0x00FFC31C 1 | awk '{print $2}' | tail -1)
rram=$(probe_read b32 0x00FFC32C 1 | awk '{print $2}' | tail -1)
echo "  FICR INFO.PART=0x${part:-unread} INFO.RRAM=0x${rram:-unread}"
if [ "$rram" = 000007f4 ]; then
  pass "the probe reports an nRF54LM20 (INFO.RRAM 2036 KB, part word 0x$part)"
else
  fail "the probe does not report 2036 KB of RRAM (INFO.RRAM 0x${rram:-unread})"
  finish
fi

# ── 4. board_hal_probe ─────────────────────────────────────────────────────
echo ""
echo "4. every method, on the DK"
LOG="$WORK/hal.log"
if ! start_and_watch "$WORK/board_hal_probe.elf" 14 "$LOG" 'board_hal_probe done'; then
  fail "board_hal_probe did not report in four starts" "$(tail -5 "$LOG")"
  finish
fi
protect=$("$NRFUTIL" device protection-get --serial-number "$SERIAL" 2>&1 | grep -a "access status")
if grep -q "Debug access is enabled" <<< "$protect"; then
  pass "debug access is still open after a pin reset: SystemInit wrote the TAMPC signals open"
else
  fail "debug access is closed after a pin reset" "$protect"
fi
check() {
  # check <label> <want> [<text>]: the probe's value for label equals want
  local got; got=$(value "$1" "$LOG")
  if [ "$got" = "$2" ]; then pass "${3:-$1} = $2"; else fail "${3:-$1}: wanted $2, got ${got:-nothing}"; fi
}
in_range() {
  # in_range <label> <lo> <hi> [<text>]
  local got; got=$(value "$1" "$LOG")
  if [ -n "$got" ] && [ "$got" -ge "$2" ] && [ "$got" -le "$3" ]; then
    pass "${4:-$1} = $got, within $2 to $3"
  else
    fail "${4:-$1}: wanted $2 to $3, got ${got:-nothing}"
  fi
}
check "driven after set 1" 1 "the LED pin driven after set 1"
check "driven after set 0" 0 "the LED pin driven after set 0"
check "driven after toggle" 1 "the LED pin after a toggle"
check "driven after second toggle" 0 "the LED pin after a second toggle"
check "button with pull-up" 1 "button 1 with its pull-up"
check "button with pull-down" 0 "button 1 with its pull-down"
check "pin past port 0 reads" 0 "a pin port 0 lacks reads 0"
check "pin past port 2 reads" 0 "a pin port 2 lacks reads 0"
check "ticks_us nonzero" 1 "the GRTC clock has counted"
in_range "cycles in 1000 us" 126000 130000 "the cycles the core counted in a 1000 us GRTC delay at 128 MHz"
in_range "ticks_us advanced" 1000 1100 "ticks_us across a 1000 us delay"
# The GRTC against the 32 MHz crystal over 2 s: both crystals are within
# 20 ppm, so the bound is 300.  The GRTC on the RC oscillator, which it
# used before it selected the 32.768 kHz crystal, read about -2850.
check "crystal started" 1 "the probe started the 32 MHz crystal"
in_range "grtc error ppm" -300 300 "the GRTC against the 32 MHz crystal, in parts per million"
in_range "delay_ms(20) us" 19990 20200 "the GRTC microseconds across delay_ms(20)"
in_range "ticks_ms in 50 ms" 50 51 "ticks_ms across delay_ms(50)"
check "block count" 64 "the RRAM block device's blocks"
check "block size" 512 "the block size"
check "erase rc" 0 "hal.block.erase_arm"
check "erase await" 0 "the erase's Future"
check "erased buffer bytes" 512 "an erased block reads 0xFF"
check "write rc" 0 "hal.block.write_arm"
check "write await" 0 "the write's Future"
check "read rc" 0 "hal.block.read_arm"
check "read await" 0 "the read's Future"
check "read back bytes" 512 "the block reads back as written"
check "pll currentfreq" 1 "OSCILLATORS.PLL.CURRENTFREQ (128 MHz)"
check "icache enable" 1 "the instruction cache is enabled"
check "dbgen" 1 "TAMPC DOMAIN DBGEN is written open"
check "niden" 1 "TAMPC DOMAIN NIDEN is written open"
check "spiden" 1 "TAMPC DOMAIN SPIDEN is written open"
check "spniden" 1 "TAMPC DOMAIN SPNIDEN is written open"
check "ap dbgen" 1 "TAMPC AP DBGEN is written open"
check "glitchdet config" 0 "the glitch detector is off"
check "vregmain dcdcen" 1 "the main regulator is the DC/DC converter, the board's default"
check "rram kb" 2036 "FICR INFO.RRAM"
te=$(value "trim entries" "$LOG"); tm=$(value "trim matching" "$LOG")
# A trim target can be a register that reads back differently from what
# was written, so a few of the entries need not read back.
if [ -n "$te" ] && [ "$te" -gt 0 ] && [ $((tm * 10)) -ge $((te * 9)) ]; then
  pass "the factory trim: $te entries copied, $tm of their targets read back the value"
else
  fail "the factory trim: $te entries, $tm matching"
fi
# The DC/DC enable survives a reset from the debug port (a pin reset clears
# it), and Nordic's images set it.  It is cleared from the probe, the chip is
# reset that way, and SystemInit must have written the board's default again.
wait_probe
if timeout 20 probe-rs write --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" b32 0x50120600 0 > /dev/null 2>&1; then
  set_on=$(probe_read b32 0x50120600 1 | awk '{print $2}' | tail -1)
  wait_probe
  timeout 20 probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" > /dev/null 2>&1
  sleep 2
  left=$(probe_read b32 0x50120600 1 | awk '{print $2}' | tail -1)
  if [ "$set_on" = 00000000 ] && [ "$left" = 00000001 ]; then
    pass "VREGMAIN.DCDCEN cleared from the probe reads 0 and reads 1 after a reset from the debug port: SystemInit writes the board's default back"
  else
    fail "VREGMAIN.DCDCEN after a reset from the debug port: set to '${set_on:-unread}', read back '${left:-unread}'"
  fi
else
  fail "VREGMAIN.DCDCEN could not be written from the probe"
fi
hc=$(value "hfxo intcap" "$LOG"); lc=$(value "lfxo intcap" "$LOG")
if [ -n "$hc" ] && [ "$hc" -gt 0 ] && [ "$hc" -lt 64 ] && [ -n "$lc" ] && [ "$lc" -gt 0 ] && [ "$lc" -lt 512 ]; then
  pass "the crystals' load capacitors: HFXO INTCAP $hc, LFXO INTCAP $lc"
else
  fail "the crystals' load capacitors: HFXO INTCAP '$hc', LFXO INTCAP '$lc'"
fi

# ── 5. the console UART ────────────────────────────────────────────────────
echo ""
echo "5. VCOM0 echo"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
else
  boot "$WORK/uart_echo.elf" || fail "uart_echo could not be flashed and started"
  sleep 3
  stty -F "$COM" 115200 raw -echo -hupcl
  timeout 6 cat "$COM" > "$WORK/com.log" 2>/dev/null &
  reader=$!
  sleep 0.5
  printf 'The quick brown fox 0123456789\n' > "$COM"
  wait "$reader" 2>/dev/null
  if grep -aq 'The quick brown fox 0123456789' "$WORK/com.log"; then
    pass "a string sent to VCOM0 comes back through UARTE30 at 115200 baud"
  else
    fail "the echo did not come back" "$(xxd "$WORK/com.log" | head -3)"
  fi
fi

# ── 5b. hal.uart.try_write_byte ────────────────────────────────────────────
echo ""
echo "5b. VCOM0 through try_write_byte"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
else
  stty -F "$COM" 115200 raw -echo -hupcl
  timeout 12 cat "$COM" > "$WORK/try.log" 2>/dev/null &
  reader=$!
  boot "$WORK/uart_try_write.elf" || fail "uart_try_write could not be flashed and started"
  wait "$reader" 2>/dev/null
  # The 256 bytes sit between the banner's newline and the line's.
  if python3 - "$WORK/try.log" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
i = d.find(b'try_write ready\n')
j = d.find(b'\ntry_write ', i)
body = d[i + len(b'try_write ready\n'):j]
ok = body == bytes(range(256)) + bytes((7 * k) & 255 for k in range(259))
tail = d[j + 1:].split()
busy = int(tail[2]) if len(tail) >= 3 else -1
refused = int(tail[3]) if len(tail) >= 4 else -1
sys.exit(0 if ok and busy > 0 and refused == 1 else 1)
PY
  then
    pass "256 bytes through hal.uart.try_write_byte and a packet of 259 through try_write_buf arrive whole and in order, and the transmitter answered -1 while they were in it"
  else
    fail "the bytes of try_write_byte did not come back whole and in order" "$(xxd "$WORK/try.log" | head -4)"
  fi
fi

# ── 5c. the interrupt form of the echo, counted ────────────────────────────
echo ""
echo "5c. VCOM0 interrupt-form echo: entries of the handler for each byte"
# The host half is the nRF52840-DK's: it sends a counting pattern as fast
# as the port takes it and checks the echo.  The probe reports on RTT after
# the burst, so the burst is sent first and the RTT read after it.  A run
# whose RTT lacks the report is made again, up to three times.
HOST="$REPO/orbit/bsp/nordic/nrf52/nrf52840-dk/tests/uart_echo_host.py"
BURST=$(sed -n 's/^const BURST = //p' "$HERE/uart_echo_irq.nv")
irq_run() {
  # irq_run <baud>: the probe at that rate, a burst of $BURST bytes, the report
  local baud="$1" try host
  sed "s/^const BAUD = .*/const BAUD = $baud/" "$HERE/uart_echo_irq.nv" > "$WORK/uart_echo_irq_$baud.nv"
  if ! build "uart_echo_irq_$baud" "$WORK/uart_echo_irq_$baud.nv" --hci-uart=physical; then
    fail "uart_echo_irq at $baud baud does not build" "$(grep -E 'error' "$WORK/uart_echo_irq_$baud.log" | head -4)"
    return
  fi
  for try in 1 2 3; do
    boot "$WORK/uart_echo_irq_$baud.elf" || { LOST=$((LOST + 1)); continue; }
    sleep 1.5
    host=$(python3 "$HOST" "$COM" "$baud" "$BURST")
    watch_rtt 6 "$WORK/irq_$baud.log" "$WORK/uart_echo_irq_$baud.elf"
    grep -aq 'entries per 1000 bytes=' "$WORK/irq_$baud.log" && break
    LOST=$((LOST + 1))
  done
  LOG="$WORK/irq_$baud.log"
  echo "  $baud baud: $host; entries=$(value entries "$LOG") per 1000 bytes=$(value 'entries per 1000 bytes' "$LOG") us=$(value us "$LOG")"
  if grep -q "sent=$BURST echoed=$BURST wrong=0 " <<< "$host" && [ "$(value echoed "$LOG")" = "$BURST" ]; then
    pass "$baud baud: all $BURST bytes sent back in order"
  else
    fail "$baud baud: the burst did not come back whole" "$host"
  fi
  # A handler pended a second time for a byte shows as about 2000.
  in_range "entries per 1000 bytes" 1000 1050 "$baud baud: the UARTE30 handler's entries for each 1000 bytes"
}
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
else
  irq_run 115200
  irq_run 1000000
fi

# ── 6. radio_tx ────────────────────────────────────────────────────────────
echo ""
echo "6. radio_tx"
SCAN="$WORK/scan.log"
scan_ok=0
if command -v bluetoothctl > /dev/null 2>&1 && hciconfig hci0 2> /dev/null | grep -q 'UP RUNNING'; then
  scan_ok=1
fi
TXLOG="$WORK/tx.log"
if true; then
  # The scan runs beside the start, so the packets the probe sends in its
  # first seconds are heard.
  if [ "$scan_ok" = 1 ]; then
    timeout 30 bluetoothctl --timeout 26 scan le > "$SCAN" 2>&1 &
    scanner=$!
  fi
  start_and_watch "$WORK/radio_tx.elf" 16 "$TXLOG" 'radio_tx done'
  [ "$scan_ok" = 1 ] && wait "$scanner" 2>/dev/null
  LOG="$TXLOG"
  check "xotuned" 1 "the 32 MHz crystal is tuned before the radio is used"
  for ch in 37 38 39; do
    sent=$(value "sent$ch" "$TXLOG")
    if [ "$sent" = 24 ]; then
      pass "channel $ch: 24 of 24 packets ran to DISABLED"
    else
      fail "channel $ch: ${sent:-no} packets of 24 ran to DISABLED"
    fi
  done
  rdy=$(value "compare->ready ticks min" "$TXLOG")
  addr=$(value "compare->address ticks min" "$TXLOG")
  end=$(value "compare->end ticks min" "$TXLOG")
  # TIMER10 counts 32 MHz.  The fast ramp-up is about 40 us from TXEN to
  # the ready state; the end of the access address follows 40 us after
  # START; the 20-byte PDU and the CRC take 184 us after that.
  if [ -n "$rdy" ] && [ "$rdy" -ge 1100 ] && [ "$rdy" -le 1500 ]; then
    pass "compare to READY: $rdy ticks ($(( rdy * 10 / 32 )) tenths of a microsecond), the fast ramp-up"
  else
    fail "compare to READY: ${rdy:-nothing} ticks, wanted 1100 to 1500"
  fi
  if [ -n "$end" ] && [ -n "$addr" ] && [ $((end - addr)) -ge 5600 ] && [ $((end - addr)) -le 6200 ]; then
    pass "ADDRESS to END: $((end - addr)) ticks, the 20-byte PDU and the CRC (about 184 us)"
  else
    fail "ADDRESS to END: $((end - addr)) ticks, wanted 5600 to 6200"
  fi
  err=$(value "grtc error us min" "$TXLOG")
  if [ -n "$err" ] && [ "$err" -ge 70 ] && [ "$err" -le 90 ]; then
    pass "the GRTC time of the first bit after the access address, less the compare time: $err us"
  else
    fail "the GRTC error is ${err:-nothing} us, wanted 70 to 90"
  fi
  taken=$(value "isr taken" "$TXLOG"); ent=$(value "isr entry ticks" "$TXLOG")
  if [ "$taken" = 1 ] && [ -n "$ent" ] && [ "$ent" -gt 0 ] && [ "$ent" -lt 640 ]; then
    pass "the END interrupt was taken once, with an entry latency of $ent ticks ($(( ent * 10 / 32 )) tenths of a microsecond)"
  else
    fail "the END interrupt: taken '$taken', entry '$ent' ticks"
  fi
  if [ "$scan_ok" = 1 ]; then
    if grep -a 'EF:54:01:C0:DE:51 NOVO-C0' "$SCAN" | grep -aq NEW; then
      pass "a host scan lists EF:54:01:C0:DE:51 NOVO-C0, so the packet's access address, whitening and CRC are right"
    else
      fail "the host scan did not list EF:54:01:C0:DE:51 NOVO-C0" "$(grep -a 'Device' "$SCAN" | head -3)"
    fi
  else
    skip "no bluetoothctl or no host controller: the packet on air is not checked"
  fi
fi

# ── 7. radio_rx ────────────────────────────────────────────────────────────
echo ""
echo "7. radio_rx"
RXLOG="$WORK/rx.log"
if true; then
  # The host controller advertises manufacturer data holding the text
  # HOSTRX, which the probe looks for in the packets it receives; the
  # other packets on air are counted.
  adv=0
  if [ "$scan_ok" = 1 ]; then
    { printf 'menu advertise\nmanufacturer 0xffff 0x48 0x4f 0x53 0x54 0x52 0x58\ninterval 100 100\nback\nadvertise on\n'; sleep 50; \
      printf 'advertise off\nquit\n'; } | timeout 56 bluetoothctl > "$WORK/adv.log" 2>&1 &
    advertiser=$!
    adv=1
  fi
  start_and_watch "$WORK/radio_rx.elf" 22 "$RXLOG" 'seen='
  [ "$adv" = 1 ] && wait "$advertiser" 2>/dev/null
  LOG="$RXLOG"
  seen=$(value seen "$RXLOG"); marked=$(value marked "$RXLOG"); bad=$(value bad "$RXLOG")
  echo "  seen=${seen:-none} marked=${marked:-none} bad=${bad:-none}"
  if [ -n "$seen" ] && [ "$seen" -ge 1 ]; then
    pass "the receiver counted $seen packets whose CRC matched"
  else
    fail "the receiver counted no packet with a good CRC in 22 s" "$(tail -3 "$RXLOG")"
  fi
  if [ "$adv" = 1 ]; then
    # The advertiser's address, as the radio stores it: the six bytes of
    # the host controller's BD address, least significant first.
    host=$(hciconfig hci0 | sed -n 's/.*BD Address: \([0-9A-F:]*\) .*/\1/p' | tr 'A-F' 'a-f' | awk -F: '{print $6$5$4$3$2$1}')
    if [ -n "$marked" ] && [ "$marked" -ge 1 ] \
       && sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$RXLOG" | tr -d '\r' | grep -aq "^rx ch=3[789] pdu=....${host}.*484f53545258"; then
      pass "the receiver printed the host controller's advertisement (its address ${host}, the data HOSTRX), $marked packets of it"
    else
      fail "the host's advertisement was not received" "$(grep -a 'Failed\|rx ch' "$RXLOG" | head -3)"
    fi
  else
    skip "no bluetoothctl or no host controller: the receiver's known packet is not checked"
  fi
fi

# ── 8. the Controller's HCI over UART ──────────────────────────────────────
echo ""
echo "8. HCI over UART"
PY="${NOVO_BENCH_PYTHON:-python3}"
CHECK="$REPO/orbit/ble/autopts/controller/hci_nrf54_check.py"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
elif ! "$PY" -c 'import serial, cryptography' > /dev/null 2>&1; then
  skip "$PY lacks pyserial or cryptography; NOVO_BENCH_PYTHON names a Python that has them"
elif [ ! -f "$WORK/hci_nrf54.elf" ]; then
  fail "the Controller image was not built"
else
  boot "$WORK/hci_nrf54.elf" || fail "hci_nrf54 could not be flashed and started"
  sleep 1
  if "$PY" "$CHECK" --port "$COM" --rounds 500 > "$WORK/hci.log" 2>&1; then
    pass "the Host's checks over VCOM0 pass: $(grep -a 'passed' "$WORK/hci.log" | tail -1)"
  else
    fail "the Host's checks over VCOM0 failed" "$(grep -a 'FAIL\|Error\|passed' "$WORK/hci.log" | head -6)"
  fi
  # The first Command Complete after a reset of the chip comes in less than a second.
  if "$PY" "$REPO/orbit/ble/autopts/controller/hci_nrf54_boot_check.py" --port "$COM" \
       --probe "$NOVO_BENCH_NRF54" --rounds 3 > "$WORK/hci_boot.log" 2>&1; then
    pass "the Controller answers its first Command less than 1 s after a reset: $(tail -1 "$WORK/hci_boot.log")"
  else
    fail "the Controller was slow to answer after a reset" "$(grep -a 'FAIL\|Error' "$WORK/hci_boot.log" | head -3)"
  fi
fi

# ── the last image ─────────────────────────────────────────────────────────
echo ""
echo "starts that did not report: $LOST"
echo ""
echo "the last image"
if boot "$WORK/blink.elf"; then
  pass "blink is the image left on the board"
else
  fail "blink could not be left on the board"
fi
finish
