#!/bin/bash
# The nRF52840-DK package's suite: the board's HAL, the nRF52 family's
# drivers in novo-lang, built for the board and run on it.
#
#   bash tests/run.sh                                   # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/run.sh  # and the bench
#
# The board's hooks are the nRF52 family runtime's impl of ChipRuntime
# (../../runtime/startup.nv), over the GPIO, UARTE, SAADC and
# TIMER drivers, which the runtime names itself; the chip's
# src/chip.nv builds the runtime's value from the instances they drive
# (P0, UARTE0, SAADC) and the UART's flow control.
# embedded-hal-nv implements its traits for the board's handles over
# those hooks.  tests/board_hal_probe.nv calls every method
# of the handles, through the traits, and prints what each returned.  It
# is built with `--hci-uart=physical`, so the UART methods drive UARTE0,
# which the DK routes to the J-Link's virtual COM port, and with `--cov`,
# so the image records each line it runs.  Without a board the suite
# checks:
#
#   1. the probe builds, its HAL the chip's src/chip.nv and the family's
#      drivers under the family runtime's impl of ChipRuntime, and its
#      handles' methods embedded-hal-nv's; the runtime has no C file;
#   2. the image's line table names embedded_hal.nv and the drivers, so
#      a debugger stepping into one shows its file.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes the probe
# (probe-rs run, which streams RTT), writes one byte to the COM port
# when the probe asks for it and two more when it asks again, and
# checks:
#
#   3. every result: what SystemInit wrote, read back (errata 12, 31,
#      66, 108 and 182, the RAM priorities and the FPU's access; erratum
#      37's register reads 0 whatever is written),
#      the pin levels port 0 drives, button 1 read through each pull,
#      the delays against the tick counts and against the host's clock,
#      the tick counts across a busy loop with no delay, a 16-bit clock
#      on TIMER2 whose interrupt counts its wraps,
#      the supply read through hal.adc and the input it refuses, the
#      block count of hal.block, hal.usb unconfigured, the
#      clock sources' reports, the deadline, a read that UARTE0's interrupt completes,
#      the disarms and the refused second arm, and UartRx's two reads of
#      UARTE0;
#   4. line coverage, measured on the board: the coverage table is read
#      out of the DK's RAM once the probe is done, and every line with a
#      hook of embedded-hal-nv's module, of the chip's src/chip.nv, of
#      the drivers but the block device's and the USB device's
#      (tests/nvmc.sh and tests/usb.sh measure them)
#      and of the family runtime's startup.nv must have run,
#      but for the line a `cov: skip` marker excuses (erratum 136's,
#      which runs only after a reset from the reset pin).
#
# One probe-rs runs at a time on the DK's probe: the bench section waits
# for any other to finish.  It resets the board when it is done.
#
# Needs the arm-none-eabi binutils and python3; the bench needs
# probe-rs.  The compiler is $NOVO, or bin/novo in the repository this
# package sits in, whose scripts/ holds the coverage reader.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/board_hal_probe.nv"
# The embedded-hal-nv module this package builds against, whose trait
# bodies the handles' methods are.
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"

# own_hooked <stem>: the board's own files with a coverage hook in the
# image, src/chip.nv and the drivers it uses, one per line.  The block
# device's driver, nrf_nvmc.nv, the USB device's, nrf_usbd.nv, the
# watchdog's, nrf_wdt.nv, the I2C and SPI drivers, nrf_twim.nv and
# nrf_spim.nv, and the external flash's, nor_mx25r.nv (the part's rules) and
# nrf_qspi_nor.nv (the QSPI bus), are in the image and the probe drives none
# of them: tests/nvmc.sh, tests/usb.sh, tests/watchdog.sh, tests/bus.sh and
# tests/qspi.sh measure their lines.  The clock on an RTC, nrf_rtc_clock.nv,
# is in the image beside the TIMER clock and runs only in an image whose
# manifest says `[power] timebase = "rtc"`: the sensor logger of
# examples/embedded/power_logger is that image, and its arithmetic is
# measured under QEMU by tests/embedded/test_power_depth.sh.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" \
    | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/nrf_nvmc\.nv$' -e '/nrf_usbd\.nv$' -e '/nrf_wdt\.nv$' -e '/nrf_twim\.nv$' -e '/nrf_spim\.nv$' -e '/nor_mx25r\.nv$' -e '/nrf_qspi_nor\.nv$' -e '/nrf_rtc_clock\.nv$'
}
CHIP=nRF52840_xxAA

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
echo "  bsp-nrf52840-dk — the nRF52 drivers and the embedded-hal-nv handles on the board"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-objdump arm-none-eabi-nm python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_hal_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/probe.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk --hci-uart=physical --cov \
      --memory-report=none -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$ELF" ]; then
  pass "the probe builds for nrf52840-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if [ -n "$SOURCE" ] && grep -q "module(s) from embedded-hal-nv" "$WORK/build.log"; then
  pass "the build takes the handles' implementation from embedded-hal-nv"
else
  fail "the build did not assemble embedded-hal-nv" "$(grep '^novo:' "$WORK/build.log" | head -6)"
fi
if grep -q "the impl's serial_interrupt is the handler of UARTE0" "$WORK/build.log" \
   && ! grep -qE "nrf(51)?_hal" "$WORK/build.log" \
   && grep -q "the family runtime's hooks are the impl of ChipRuntime for Nrf52Runtime (built by 'runtime'): 17 hooks, 5 of them overridden" "$WORK/build.log" \
   && grep -q "linking family runtime .*/nordic/nrf52/runtime (runtime_contract 1)" "$WORK/build.log" \
   && grep -q "nrf_uarte" "$WORK/build.log" && grep -q "nrf_gpio" "$WORK/build.log" \
   && grep -q "nrf_uptime_clock" "$WORK/build.log" && grep -q "nrf_saadc" "$WORK/build.log"; then
  pass "the board's HAL is its chip's src/chip.nv and the family's drivers, under the family runtime's impl of ChipRuntime in the package tree"
else
  fail "the build did not link the family's drivers" "$(grep '^novo:' "$WORK/build.log" | head -8)"
fi
if grep -qF "novo: the board's drivers: hal.gpio on NrfGpio (hal_gpio), hal.timer on NrfUptimeClock (hal_timer), hal.adc on Nrf52Adc (hal_adc), hal.i2c on NrfI2c (hal_i2c), hal.spi on NrfSpi (hal_spi), hal.watchdog on NrfWdt (hal_watchdog), hal.block on NrfNvmc (hal_block), hal.usb on NrfUsbd (hal_usb)" "$WORK/build.log"; then
  pass "hal.gpio, hal.timer, hal.adc, hal.i2c, hal.spi, hal.watchdog, hal.block and hal.usb call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
# Each hook is the family runtime's impl over the drivers: its
# line-table rows are in startup.nv and the drivers' files, and the
# runtime has no C file.
rows_hal=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null \
             | awk '$1 == "startup.nv" || $1 == "nrf_uarte.nv" || $1 == "nrf_gpio.nv" || $1 == "nrf_uptime_clock.nv" || $1 == "nrf_saadc.nv"' | wc -l)
if [ "$rows_hal" -gt 0 ] && [ ! -e "$PKG/../runtime/chip_init.c" ] \
   && [ -z "$(find "$PKG/../runtime" -name '*.c')" ]; then
  pass "the hooks are the family runtime's impl over the drivers ($rows_hal line-table rows), and the runtime has no C file"
else
  fail "the hooks are not the family runtime's impl" "rows=$rows_hal"
fi
if grep -q " T SystemInit$" <<< "$(arm-none-eabi-nm "$ELF")" \
   && grep -q '^startup.nv ' <<< "$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null)"; then
  pass "SystemInit is the family runtime's @system_init, in startup.nv's line table"
else
  fail "SystemInit is not the novo-lang one"
fi

# ── 2. the line table ──────────────────────────────────────────────────────
echo ""
echo "2. the debugger's view"
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null \
         | awk '$1 == "embedded_hal.nv"' | wc -l)
if [ "$rows" -gt 0 ]; then
  pass "the line table attributes $rows rows to embedded_hal.nv"
else
  fail "the line table names no row in embedded_hal.nv"
fi

# ── 3. the bench ───────────────────────────────────────────────────────────
echo ""
echo "3. every method, on the DK"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1015:<serial>) to run sections 3 and 4"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi
COM="/dev/serial/by-id/usb-SEGGER_J-Link_${NOVO_BENCH_DK##*:}-if00"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
  finish
fi

while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
stty -F "$COM" 115200 raw -echo -hupcl
timeout 35 cat "$COM" > "$WORK/com.log" 2>/dev/null &
reader=$!
timeout 35 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" \
  > "$WORK/rtt.log" 2>&1 &
runner=$!
sent=""; sent2=""; sent3=""
for _ in $(seq 1 300); do
  if [ -z "$sent" ] && grep -aq 'send a byte' "$WORK/rtt.log"; then
    sleep 0.2
    printf 'x' > "$COM"
    sent=1
  fi
  if [ -z "$sent2" ] && grep -aq 'send two bytes' "$WORK/rtt.log"; then
    sleep 0.2
    printf 'yz' > "$COM"
    sent2=1
  fi
  if [ -z "$sent3" ] && grep -aq 'send one more byte' "$WORK/rtt.log"; then
    sleep 0.2
    printf 'w' > "$COM"
    sent3=1
  fi
  grep -aq 'probe done' "$WORK/rtt.log" && break
  sleep 0.1
done
kill "$runner" 2> /dev/null
wait "$runner" 2> /dev/null
kill "$reader" 2> /dev/null
wait "$reader" 2> /dev/null

# RTT as probe-rs prints it: `[Terminal] ` where each read of the
# channel starts, which can be inside a line, and the host's time,
# `HH:MM:SS.mmm: `, at the start of each line.
out=$(sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$WORK/rtt.log")
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' "$WORK/rtt.log" | tail -24)"; fi
}
if grep -q '^ok' "$WORK/com.log"; then
  pass "UartTx.init, write_byte and write_bytes write 'ok' to UARTE0, read on the COM port"
else
  fail "no 'ok' on the COM port" "$(od -c "$WORK/com.log" | head -3)"
fi
expect "sysinit erratum 12=1"          "SystemInit's erratum 12: the COMP ladder's calibration from FICR reads back"
expect "sysinit erratum 31=1"          "erratum 31: the CLOCK's calibration from FICR reads back"
expect "sysinit erratum 66 words=17"   "erratum 66: all seventeen TEMP calibration words read back from their FICR words"
expect "sysinit erratum 108=1"         "errata 108, 115 and 217: the RAM setting from FICR reads back"
expect "sysinit erratum 182=1"         "erratum 182: bit 10 of RADIO + 0x73C reads back set"
expect "sysinit ram priorities=7"      "the seven RAM priorities read back, the radio and the CCM highest"
expect "sysinit cpacr fpu=1"           "CPACR gives the FPU full access"
expect "driven after set 1=1"          "GpioOut.set 1 drives LED1's pin high (P0 OUT)"
expect "driven after set 0=0"          "GpioOut.set 0 drives it low"
expect "driven after toggle=1"         "GpioOut.toggle drives it high from low"
expect "driven after second toggle=0"  "and low again"
expect "button with pull-up=1"         "GpioOut.mode 2 and get: an idle button 1 reads high through the pull-up"
expect "button with pull-down=0"       "GpioOut.mode 3 and get: low through the pull-down"
expect "button as a plain input"       "GpioOut.mode 0 makes it a plain input"
expect "port 1 driven after set 1=1"   "GpioOut.set 1 on P1.10 (pin 42) drives it high (P1 OUT)"
expect "port 1 reads after set 1=1"    "GpioOut.get reads P1.10 high through its input buffer"
expect "port 1 reads after set 0=0"    "and low after GpioOut.set 0"
expect "port 1 reads after toggle=1"   "GpioOut.toggle drives P1.10 high from low"
expect "port 1 reads after second toggle=0" "and low again"
expect "absent pin reads=0"            "P1.16 (pin 48), which the chip lacks, reads 0"
expect "i2c write to nobody=0"         "BoardI2c.write to an address nobody answers is false, through the TWIM driver"
expect "i2c read from nobody=-1"       "BoardI2c.read answers None"
expect "i2c write_read to nobody=-1"   "BoardI2c.write_read answers None"
expect "i2c write_reg to nobody=0"     "I2cBus.write_reg answers false"
expect "i2c read_reg from nobody=-1"   "I2cBus.read_reg answers None"
expect "spi transfer=255"              "BoardSpi.transfer on a bus no device drives answers 0xFF, MISO's pull-up through the SPIM driver"
expect "spi read length=2"             "BoardSpi.read(2) answers two bytes"
expect "absent pin left the ports=1"   "and mode, set and toggle on it leave port 0 and port 1 as they were"
expect "ticks at the first reading above 0=1" "the board's clock counts from reset: SystemInit started it, so the first reading is past 0"
ms_el=$(sed -n 's/^delay ms elapsed=\([0-9]*\)$/\1/p' <<< "$out")
us_el=$(sed -n 's/^delay us elapsed=\([0-9]*\)$/\1/p' <<< "$out")
if [ "$ms_el" = 25 ] || [ "$ms_el" = 26 ]; then
  pass "Timer.delay_ms(20) + delay_us(5000) are $ms_el ms by Timer.ticks_ms (25, or 26 across a millisecond)"
else
  fail "Timer.delay_ms(20) + delay_us(5000) are ${ms_el:-no} ms by Timer.ticks_ms, not 25 or 26"
fi
if [ -n "$us_el" ] && [ "$us_el" -ge 25000 ] && [ "$us_el" -le 25500 ]; then
  pass "and $us_el us by Timer.ticks_us, 25000 to 25500"
else
  fail "and ${us_el:-no} us by Timer.ticks_us, not 25000 to 25500"
fi
# The busy loop is 200000 rounds of a few instructions at 64 MHz: some
# tens of milliseconds, and never 0, which the clock read when it was
# the sum of the delays.
busy_us=$(sed -n 's/^busy loop us=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$busy_us" ] && [ "$busy_us" -ge 1000 ] && [ "$busy_us" -le 1000000 ]; then
  pass "a busy loop with no delay advances Timer.ticks_us: $busy_us us"
else
  fail "a busy loop with no delay read ${busy_us:-no} us on Timer.ticks_us, not 1000 to 1000000"
fi
small_el=$(sed -n 's/^small clock elapsed=\([0-9]*\)$/\1/p' <<< "$out")
board_el=$(sed -n 's/^board clock elapsed=\([0-9]*\)$/\1/p' <<< "$out")
small_h=$(sed -n 's/^small clock halves=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$small_el" ] && [ -n "$board_el" ] && [ "$board_el" -ge 500000 ] \
   && [ $(( small_el - board_el )) -le 20 ] && [ $(( board_el - small_el )) -le 20 ] \
   && [ -n "$small_h" ] && [ "$small_h" -ge 15 ]; then
  pass "a 16-bit uptime clock on TIMER2 counts $small_el us to the board's $board_el, across $small_h halves its interrupt counted"
else
  fail "the 16-bit uptime clock on TIMER2 does not keep the board's time" "small=${small_el:-none} board=${board_el:-none} halves=${small_h:-none}"
fi
expect "board halves unchanged by a spurious interrupt=1" "TIMER1's handler with neither compare event set leaves the number of halves alone"
wall=$(python3 - "$WORK/rtt.log" <<'EOF'
import re, sys
stamps = {}
for line in open(sys.argv[1], errors="replace"):
    line = line.replace("[Terminal] ", "").rstrip("\n")
    m = re.match(r"^(\d+):(\d+):(\d+\.\d+): (wall start|wall end)$", line)
    if m:
        h, mi, s, what = m.groups()
        stamps[what] = int(h) * 3600 + int(mi) * 60 + float(s)
if len(stamps) == 2:
    print(round(stamps["wall end"] - stamps["wall start"], 2))
EOF
)
if [ -n "$wall" ] && python3 -c "import sys; sys.exit(0 if 1.8 <= $wall <= 2.3 else 1)"; then
  pass "Timer.delay_ms(2000) takes ${wall} s by the host's clock"
else
  fail "Timer.delay_ms(2000) took ${wall:-an unknown time} s by the host's clock, not 1.8 to 2.3"
fi
# The supply of a DK on USB or a coin cell is 1700 to 3600 mV, the
# range the chip runs in; the count and the millivolts are two
# conversions of it, so they agree through 3600 mV over 4096 steps to
# within 30 mV.
adc_raw=$(sed -n 's/^adc vdd raw=\([0-9]*\)$/\1/p' <<< "$out")
adc_mv=$(sed -n 's/^adc vdd mv=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$adc_raw" ] && [ -n "$adc_mv" ] && [ "$adc_mv" -ge 1700 ] && [ "$adc_mv" -le 3600 ] \
   && [ $(( adc_raw * 3600 / 4096 - adc_mv )) -le 30 ] && [ $(( adc_mv - adc_raw * 3600 / 4096 )) -le 30 ]; then
  pass "hal.adc reads the supply through the SAADC: raw=$adc_raw, $adc_mv mV"
else
  fail "hal.adc's reading of the supply is not 1700 to 3600 mV with read and read_mv agreeing" "raw=${adc_raw:-none} mv=${adc_mv:-none}"
fi
expect "adc input 9=-1"                "hal.adc.read answers -1 for an input the board does not have"
expect "adc input 9 mv=-1"             "and so does hal.adc.read_mv"
expect "block count=8"                 "hal.block counts the eight blocks of the board's flash region, through the NVMC driver"
expect "usb configured=0"              "hal.usb's device, the USBD driver, is not configured before it is enabled"
expect "hf clock started=1"            "hal.clock.hf_start starts the 32 MHz crystal, and hf_started reports it"
expect "lf clock started=1"            "hal.clock.lf_start starts the 32.768 kHz crystal, and lf_started reports it"
expect "deadline=0"                    "AsyncDeadline.after_us_arm resolves with 0"
expect "deadline irqs=0"               "before the arm returns (deadline_irqs 0)"
expect "deadline disarm=0"             "so deadline_disarm finds nothing armed"
expect "read disarm when idle=0"       "read_disarm with nothing armed answers false"
expect "read disarm when armed=1"      "read_disarm of a read armed before a byte arrived answers true"
expect "second arm=-1"                 "a second read_arm while one is outstanding is refused with -1"
if [ -n "$sent" ]; then
  expect "read=120"                    "AsyncRead.read_arm resolves the caller's Future with the byte sent to UARTE0"
else
  fail "the probe never asked for a byte"
fi
expect "read irqs=1"                   "from UARTE0's end-of-receive interrupt (read_irqs 1)"
expect "try with nothing waiting=-1"   "UartRx.try_read_byte answers None at once when nothing is waiting"
expect "read_byte=121"                 "UartRx.read_byte waits for the next byte on UARTE0"
expect "try_read_byte=122"             "UartRx.try_read_byte answers the one after it"
expect "hal read_byte=119"             "hal.uart.read_byte, the board's hook, waits for a byte on UARTE0"
expect "dma bytes=285"                 "the DMA transmit's Bytes value is 285 bytes, more than one EasyDMA transfer"
expect "dma=0"                         "hal.uart.dma_tx_start starts the transmit"
expect "dma second=-1"                  "a second transmit while one runs is refused with -1"
expect "dma second resolved=-1"         "and its Future resolves with -1"
expect "dma done=0"                    "the transmit's Future resolves with 0 when the last byte has gone"
expect "dma empty=0"                   "an empty transmit answers 0"
expect "dma empty resolved=0"          "and resolves its Future at once"
expect "lf clock stopped=1"            "the low-frequency clock is stopped before the idle task's timer is used"
idle_first=$(sed -n 's/^first sleep_ms(50) us=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$idle_first" ] && [ "$idle_first" -ge 50000 ] && [ "$idle_first" -le 51000 ]; then
  pass "the first sleep_ms(50), while the low-frequency clock starts and the idle task spins, is $idle_first us by the board's clock"
else
  fail "the first sleep_ms(50) is ${idle_first:-no} us by the board's clock, not 50000 to 51000"
fi
expect "lf clock running after it=1"   "and the idle task started the low-frequency clock"
idle_1000=$(sed -n 's/^sleep_ms(1000) us=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$idle_1000" ] && [ "$idle_1000" -ge 990000 ] && [ "$idle_1000" -le 1010000 ]; then
  pass "sleep_ms(1000), a window of the RTC, is $idle_1000 us by the board's clock (within 1 %)"
else
  fail "sleep_ms(1000) is ${idle_1000:-no} us by the board's clock, not within 1 % of 1000000"
fi
expect "short windows done=2"          "two sleeps whose deadlines are 50 us apart when the core idles both end (the RTC's compare is too short for it, and the idle task spins)"
if grep -aq '^dma 0123456789.*456789$' "$WORK/com.log" && grep -aq '^!$' "$WORK/com.log"; then
  pass "the transmit's 285 bytes reach the COM port by EasyDMA, in two transfers, and the byte written after it follows them"
else
  fail "the DMA transmit's line or the byte after it is missing on the COM port" "$(tail -c 400 "$WORK/com.log" | od -c | tail -6)"
fi
expect "probe done"                    "the probe runs to its end"

# ── 4. coverage ────────────────────────────────────────────────────────────
echo ""
echo "4. line coverage of embedded-hal-nv and the board's hooks, on the board"
# The table's address and size, from the image's symbol table.
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  stem="$WORK/_novo/board_hal_probe_nrf52840-dk"
  mapfile -t own < <(own_hooked "$stem")
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" \
             "$stem" "$SOURCE" "${own[@]}"); then
    pass "every line with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |' | paste -sd ',' | sed 's/,/, /g')"
  else
    fail "lines that did not run" "$cov"
  fi
else
  fail "the coverage table could not be read" "$(tail -3 "$WORK/read.log")"
fi
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

finish
