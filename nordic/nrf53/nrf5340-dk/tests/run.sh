#!/bin/bash
# The nRF5340-DK package's suite: the board's HAL, the Nordic drivers in
# novo-lang, built for the application core and run on it.
#
#   bash tests/run.sh                                       # builds only
#   NOVO_BENCH_NRF53=1366:1055:<serial> bash tests/run.sh   # and the bench
#
# The DK's J-Link OB answers as 1366:1055 as shipped, and as 1366:1065
# after a J-Link Commander recovery; name whichever `probe-rs list` shows.
#
# The board's hooks are the nRF53 family runtime's impl of ChipRuntime
# (../../runtime/startup.nv), over the GPIO, UARTE, SAADC and
# cycle-counter drivers the nRF52 boards use too and anomaly 44's step
# (nrf53_uarte), which the runtime names itself; the chip's src/chip.nv
# builds the runtime's value from the instances they drive (P0_S,
# UARTE0_S, SAADC_S) and the UART's flow control.
# embedded-hal-nv implements its traits for the board's handles over
# those hooks.  tests/board_hal_probe.nv calls
# every method of the handles, through the traits, and prints what each
# returned.  It is built with `--hci-uart=physical`, so the UART methods
# drive UARTE0, which the DK routes to the J-Link's first virtual COM
# port, and with `--cov`, so the image records each line it runs.
# Without a board the suite checks:
#
#   1. the probe builds, its HAL the chip's src/chip.nv and the drivers,
#      and its handles' methods embedded-hal-nv's: the image keeps or
#      inlines each of the 19 methods the probe calls, and its coverage
#      manifest names the 26 lines of embedded_hal.nv the handles run;
#      the hooks are the family runtime's impl, and its C defines none
#      of them, with no chip_init.c beside it;
#      examples/hal/blink_via_traits.nv builds for the board, its
#      Reset_Handler calls SystemInit, the runtime's `@system_init` in
#      startup.nv, and its log goes over RTT;
#   2. the image's line table names embedded_hal.nv and the drivers, so
#      a debugger stepping into one shows its file;
#   3. the chip package matches a fresh import of its SVD
#      (`novo bsp import --check`; skipped when the SVD is not cached).
#
# With NOVO_BENCH_NRF53 naming the DK's J-Link, it reads the chip's part
# and revision, flashes the probe (probe-rs run, which streams RTT),
# writes one byte to the COM port when the probe asks for it, two more
# when it asks again and one more after that, and checks:
#
#   4. the chip on the bench is an nRF5340;
#   5. every result: the pin levels port 0 drives, button 1 read through
#      each pull, the delays against the tick counts and against the
#      host's clock, hal.adc's readings, the clock sources' reports,
#      what SystemInit wrote (HFCLKCTRL, VREGMAIN, LFRC and the factory
#      trim), the deadline, a
#      read that UARTE0's interrupt completes, the disarms and the
#      refused second arm, and UartRx's two reads of UARTE0;
#   6. line coverage, measured on the board: the coverage table is read
#      out of the DK's RAM once the probe is done, and every line with a
#      hook of embedded-hal-nv's module, of the chip's src/chip.nv, of
#      the drivers and of the family runtime's startup.nv must have run,
#      but for the lines a `cov: skip` marker excuses (the errata of
#      other revisions, of a pin reset and of an interrupted LFRC
#      calibration).
#
# One probe-rs runs at a time on the DK's probe: the bench waits for any
# other to finish.  probe-rs at times prints nothing and attaches to
# nothing while other probes on the same hub are busy, so a run that
# printed nothing is run again, up to four times; so is a read.  The
# board is not reset at the end.
#
# Needs the arm-none-eabi binutils and python3; the bench needs
# probe-rs.  The compiler is $NOVO, or bin/novo in the repository this
# package sits in, whose scripts/ holds the coverage reader.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_NRF53

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/board_hal_probe.nv"
RUNTIME_C="$PKG/../runtime/hal_extern.c"
# The embedded-hal-nv module this package builds against, whose trait
# bodies the handles' methods are.
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"
CHIP=nRF5340_xxAA

# own_hooked <stem>: the board's own files with a coverage hook in the
# image, src/chip.nv and the drivers it uses, one per line.
# The block device's driver, nrf53_nvmc.nv, is in the image and the probe
# only counts its blocks: tests/flash.sh measures its lines.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/nrf53_nvmc\.nv$' -e '/nrf_wdt\.nv$'
}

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
echo "  bsp-nrf5340-dk — the Nordic drivers and the embedded-hal-nv handles on the board"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objcopy arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_nrf5340_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/probe.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf5340-dk --hci-uart=physical --cov \
      --memory-report=none -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$ELF" ]; then
  pass "the probe builds for nrf5340-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if [ -n "$SOURCE" ] && grep -q "module(s) from embedded-hal-nv" "$WORK/build.log"; then
  pass "the build takes the handles' implementation from embedded-hal-nv ($SOURCE)"
else
  fail "the build did not assemble embedded-hal-nv" "$(grep '^novo:' "$WORK/build.log" | head -6)"
fi
if grep -q "the impl's serial_interrupt is the handler of UARTE0" "$WORK/build.log" \
   && ! grep -qE "nrf(51)?_hal" "$WORK/build.log" \
   && grep -q "nrf_uarte" "$WORK/build.log" && grep -q "nrf_gpio" "$WORK/build.log" \
   && grep -q "dwt_clock" "$WORK/build.log" && grep -q "nrf53_uarte" "$WORK/build.log" \
   && grep -q "the family runtime's hooks are the impl of ChipRuntime for Nrf53Runtime (built by 'runtime'): 17 hooks, 5 of them overridden" "$WORK/build.log" \
   && grep -q "nrf_saadc" "$WORK/build.log" \
   && grep -q "linking family runtime .*/nordic/nrf53/runtime (runtime_contract 1)" "$WORK/build.log"; then
  pass "the board's HAL is its chip's src/chip.nv and the Nordic drivers, under the family runtime's impl of ChipRuntime in the package tree"
else
  fail "the build did not link the drivers and the family runtime" "$(grep '^novo:' "$WORK/build.log" | head -8)"
fi
if grep -qF "novo: the board's drivers: hal.gpio on NrfGpio (hal_gpio), hal.timer on DwtClock (hal_timer), hal.adc on Nrf53Adc (hal_adc), hal.watchdog on NrfWdt (hal_watchdog), hal.block on Nrf53Nvmc (hal_block)" "$WORK/build.log"; then
  pass "hal.gpio, hal.timer, hal.adc and hal.block call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
methods="BoardGpio_mode BoardGpio_set BoardGpio_get BoardGpio_toggle
BoardUart_init BoardUart_write_byte BoardUart_write_bytes BoardUart_read_byte
BoardUart_try_read_byte BoardUart_read_arm BoardUart_read_disarm BoardUart_read_irqs
BoardTimer_delay_ms BoardTimer_delay_us BoardTimer_ticks_ms BoardTimer_ticks_us
BoardTimer_after_us_arm BoardTimer_deadline_disarm BoardTimer_deadline_irqs"
# A device image gives user functions internal linkage, so a method the
# optimiser inlined into its callers has no symbol of its own; one kept
# as a function has a local symbol.  Either way its lines are in the
# image, which the coverage manifest below proves line by line, so this
# check only counts.
syms=$(arm-none-eabi-nm "$ELF")
kept=""
for m in $methods; do
  if grep -q " [Tt] novo_user_embedded_hal\.$m\$" <<< "$syms"; then kept="$kept $m"; fi
done
pass "the probe calls $(wc -w <<< "$methods") methods; the image keeps $(wc -w <<< "$kept") as functions and inlines the rest"
stem="$WORK/_novo/board_hal_probe_nrf5340-dk"
fid=$(awk -v f="$SOURCE" '$2 == f {print $1}' "$stem.cov.files" 2>/dev/null)
hooked=$(awk -v f="${fid:-x}" '$1 == f' "$stem.cov.lines" 2>/dev/null | wc -l)
if [ "$hooked" = 26 ]; then
  pass "the coverage manifest names the 26 lines of embedded_hal.nv the handles run"
else
  fail "the coverage manifest names $hooked lines of embedded_hal.nv, not 26"
fi
# Each hook is the family runtime's impl over the drivers: its
# line-table rows are in startup.nv and the drivers' files, and the
# family runtime's C defines none of them.
rows_hal=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null \
             | awk '$1 == "startup.nv" || $1 == "nrf_uarte.nv" || $1 == "nrf_gpio.nv" || $1 == "dwt_clock.nv" || $1 == "nrf53_uarte.nv" || $1 == "nrf_saadc.nv"' | wc -l)
if [ "$rows_hal" -gt 0 ] && [ ! -e "$RUNTIME_C" ] && [ ! -e "$PKG/../runtime/chip_init.c" ]; then
  pass "the hooks are the family runtime's impl over the drivers ($rows_hal line-table rows), and the family runtime has no C file"
else
  fail "the hooks are not the family runtime's impl" "rows=$rows_hal"
fi
if (cd "$WORK" && "$NOVO" build --target=nrf5340-dk --memory-report=none \
      -o "$WORK/blink_via_traits.elf" "$REPO/examples/hal/blink_via_traits.nv") \
      > "$WORK/bvt.log" 2>&1 && [ -f "$WORK/blink_via_traits.elf" ]; then
  arm-none-eabi-objcopy -O binary "$WORK/blink_via_traits.elf" "$WORK/bvt.bin"
  pass "examples/hal/blink_via_traits.nv builds for nrf5340-dk ($(stat -c %s "$WORK/bvt.bin") bytes)"
else
  fail "examples/hal/blink_via_traits.nv does not build" "$(tail -8 "$WORK/bvt.log")"
fi
bsyms=$(arm-none-eabi-nm "$WORK/blink_via_traits.elf" 2>/dev/null)
if grep -q " T SystemInit$" <<< "$bsyms" \
   && arm-none-eabi-objdump -d "$WORK/blink_via_traits.elf" \
        | sed -n '/<Reset_Handler>:/,/^$/p' | grep -q 'bl.*<SystemInit>' \
   && grep -q '^startup.nv ' <<< "$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/blink_via_traits.elf" 2>/dev/null)"; then
  pass "the Reset_Handler calls SystemInit, the family runtime's @system_init in startup.nv"
else
  fail "the image has no SystemInit call in its Reset_Handler"
fi
if grep -q " _SEGGER_RTT$" <<< "$bsyms"; then
  pass "the log goes over RTT: the image carries the RTT control block"
else
  fail "the image carries no RTT control block"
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

# ── 3. the import ──────────────────────────────────────────────────────────
echo ""
echo "3. the chip package against a fresh import"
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

# ── 4. the chip on the bench ───────────────────────────────────────────────
echo ""
echo "4. the chip on the bench"
if [ -z "${NOVO_BENCH_NRF53:-}" ]; then
  skip "NOVO_BENCH_NRF53 is unset; set it to the DK's J-Link (1366:1055:<serial>, or 1366:1065:<serial> after a recovery) to run sections 4 to 6"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_NRF53 is set and probe-rs is not installed"
  finish
fi
# The DK's J-Link offers three serial interfaces; VCOM0, the one wired to
# UARTE0's pins (P0.20 and P0.22), is its interface 4.
COM="/dev/serial/by-id/usb-SEGGER_J-Link_${NOVO_BENCH_NRF53##*:}-if04"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
  finish
fi
wait_probe() {
  while grep -qF -- "$NOVO_BENCH_NRF53" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
# probe_read <args>: probe-rs read, run again when it fails.
probe_read() {
  local try
  for try in 1 2 3 4; do
    wait_probe
    timeout 20 probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_NRF53" "$@" && return 0
    sleep 2
  done
  return 1
}
# FICR.INFO.PART (0x00FF020C) is 0x5340; the word at FICR + 0x134 is the
# revision Nordic's errata code reads (2 is Engineering A).
part=$(probe_read b32 0x00FF020C 1 2>/dev/null | awk '{print $2}' | tail -1)
rev=$(probe_read b32 0x00FF0134 1 2>/dev/null | awk '{print $2}' | tail -1)
if [ "$part" = 00005340 ]; then
  pass "the probe reports an nRF5340 (FICR.INFO.PART 0x$part), revision word 0x${rev:-unread}"
else
  fail "the probe does not report an nRF5340 (FICR.INFO.PART 0x${part:-unread})"
  finish
fi

# ── 5. the bench ───────────────────────────────────────────────────────────
echo ""
echo "5. every method, on the DK"
# run_bench: probe-rs run with the COM port read beside it, the bytes
# the probe asks for written to the port, until the probe prints
# `probe done`.  A run in which probe-rs printed nothing is run again.
run_bench() {
  local try runner reader i sent sent2 sent3
  for try in 1 2 3 4; do
    wait_probe
    stty -F "$COM" 115200 raw -echo -hupcl
    timeout 40 cat "$COM" > "$WORK/com.log" 2>/dev/null &
    reader=$!
    timeout 40 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_NRF53" "$ELF" \
      > "$WORK/rtt.log" 2>&1 &
    runner=$!
    sent=""; sent2=""; sent3=""
    for i in $(seq 1 350); do
      if [ -z "$sent" ] && grep -aq 'send a byte' "$WORK/rtt.log"; then
        sleep 0.2; printf 'x' > "$COM"; sent=1
      fi
      if [ -z "$sent2" ] && grep -aq 'send two bytes' "$WORK/rtt.log"; then
        sleep 0.2; printf 'yz' > "$COM"; sent2=1
      fi
      if [ -z "$sent3" ] && grep -aq 'send one more byte' "$WORK/rtt.log"; then
        sleep 0.2; printf 'w' > "$COM"; sent3=1
      fi
      grep -aq 'probe done' "$WORK/rtt.log" && break
      if [ "$i" -ge 100 ] && ! grep -aq 'Finished' "$WORK/rtt.log"; then break; fi
      sleep 0.1
    done
    sleep 0.5
    kill -TERM "$runner" 2> /dev/null
    wait "$runner" 2> /dev/null
    kill "$reader" 2> /dev/null
    wait "$reader" 2> /dev/null
    SENT="$sent"
    grep -aq 'Finished' "$WORK/rtt.log" && return 0
    sleep 2
  done
  return 1
}
SENT=""
if ! run_bench; then
  fail "probe-rs did not attach to the board in four attempts" "$(tail -5 "$WORK/rtt.log")"
  finish
fi

# RTT as probe-rs prints it: `[Terminal] ` where each read of the
# channel starts, which can be inside a line, and the host's time,
# `HH:MM:SS.mmm: `, at the start of each line.
out=$(sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$WORK/rtt.log")
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' "$WORK/rtt.log" | tail -24)"; fi
}
expect "hfclkctrl=1"                   "SystemInit leaves HFCLKCTRL at divide-by-two, 64 MHz (erratum 42)"
expect "vregmain 0x70c=101"            "and VREGMAIN's register at 0x5000470C at 0x65 (errata 64, then 69)"
expect "vregmain 0x73c=3"              "and the one at 0x5000473C at 3 (erratum 64)"
expect "lfrc 0x54c=0"                  "and LFRC's register at 0x5003254C at 0 (erratum 46)"
trims=$(sed -n 's/^trim entries=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$trims" ] && [ "$trims" -gt 0 ] && grep -qxF "trim matching=$trims" <<< "$out"; then
  pass "every one of the chip's $trims FICR.TRIMCNF entries reads back at its target: SystemInit copied the factory trim"
else
  fail "the factory trim is not in place" "$(grep '^trim' <<< "$out")"
fi
if [ "$(head -c 3 "$WORK/com.log" | od -An -c | tr -d ' \n')" = 'ok\n' ]; then
  pass "UartTx.init, write_byte and write_bytes write 'ok' to UARTE0, read on the COM port, and nothing else crosses it across three inits"
else
  fail "the COM port did not start with exactly 'ok' and a newline" "$(od -c "$WORK/com.log" | head -3)"
fi
expect "txenable before the third init=1" "after a transmit, UARTE0's TXENABLE reads 1 (anomaly 44's condition)"
expect "rxenable before the third init=1" "and its RXENABLE reads 1, the receiver started by the second init"
expect "errorsrc after the third init=0"  "the third init, after anomaly 44's sequence, leaves ERRORSRC clear"
expect "third init cycles nonzero=1"      "the cycle counter runs across the third init"
expect "third init under 1 ms=1"          "and the init takes under 1 ms: RXENABLE fell to 0, the wait did not run to its bound"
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
expect "absent pin left the ports=1"   "and mode, set and toggle on it leave port 0 and port 1 as they were"
expect "delay ms elapsed ok=1"        "Timer.delay_ms(20) + delay_us(5000) are 25 to 28 ms by Timer.ticks_ms"
expect "delay us elapsed ok=1"        "and 25000 to 28000 us by Timer.ticks_us"
expect "busy loop counted=1"          "a loop with no delay in it advances Timer.ticks_us, as the cycle counter runs through it"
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
  pass "Timer.delay_ms(2000) takes ${wall} s by the host's clock, so the core runs at the 64 MHz the board declares"
else
  fail "Timer.delay_ms(2000) took ${wall:-an unknown time} s by the host's clock, not 1.8 to 2.3"
fi
# The supply of the DK is 1700 to 3600 mV, the range the chip runs in;
# the count and the millivolts are two conversions of it, so they agree
# through 3600 mV over 4096 steps to within 30 mV.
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
expect "block count=8"                 "hal.block counts the eight blocks of the board's reserved region, through the NVMC driver"
# Against VDD/4 the supply reads 4096 × 4/6 = 2731 whatever it is; 3%
# either side, for the converter's gain and offset error (the bench has
# read 2759 and 2767, 1.0% and 1.3% high).
adc_ratio=$(sed -n 's/^adc vdd against vdd\/4=\([0-9]*\)$/\1/p' <<< "$out")
if [ -n "$adc_ratio" ] && [ "$adc_ratio" -ge 2650 ] && [ "$adc_ratio" -le 2813 ]; then
  pass "with the VDD/4 reference the supply reads $adc_ratio, the 2731 the gain and reference give"
else
  fail "with the VDD/4 reference the supply read ${adc_ratio:-nothing}, not 2650 to 2813"
fi
expect "hf clock started=1"            "hal.clock.hf_start starts the 32 MHz crystal, and hf_started reports it"
expect "lf clock started=1"            "hal.clock.lf_start starts the LFRC, and lf_started reports it"
expect "deadline=0"                    "AsyncDeadline.after_us_arm resolves with 0"
expect "deadline irqs=0"               "before the arm returns (deadline_irqs 0)"
expect "deadline disarm=0"             "so deadline_disarm finds nothing armed"
expect "read disarm when idle=0"       "read_disarm with nothing armed answers false"
expect "read disarm when armed=1"      "read_disarm of a read armed before a byte arrived answers true"
expect "second arm=-1"                 "a second read_arm while one is outstanding is refused with -1"
if [ -n "$SENT" ]; then
  expect "read=120"                    "AsyncRead.read_arm resolves the caller's Future with the byte sent to UARTE0"
else
  fail "the probe never asked for a byte"
fi
expect "read irqs=1"                   "from UARTE0's end-of-receive interrupt, on SERIAL0 (read_irqs 1)"
expect "try with nothing waiting=-1"   "UartRx.try_read_byte answers None at once when nothing is waiting"
expect "read_byte=121"                 "UartRx.read_byte waits for the next byte on UARTE0"
expect "try_read_byte=122"             "UartRx.try_read_byte answers the one after it"
expect "hal read_byte=119"             "hal.uart.read_byte, the board's hook, waits for a byte on UARTE0"
expect "dma bytes=285"                 "the DMA transmit's Bytes value is 285 bytes, more than one transfer"
expect "dma=0"                         "hal.uart.dma_tx_start starts the transmit"
expect "dma second=-1"                  "a second transmit while one runs is refused with -1"
expect "dma second resolved=-1"         "and its Future resolves with -1"
expect "dma done=0"                    "the transmit's Future resolves with 0 when the last byte has gone"
expect "dma empty=0"                   "an empty transmit answers 0"
expect "dma empty resolved=0"          "and resolves its Future at once"
if grep -aq '^dma 0123456789.*456789$' "$WORK/com.log" && grep -aq '^!$' "$WORK/com.log"; then
  pass "the transmit's 285 bytes reach the COM port by EasyDMA, in two transfers, and the byte written after it follows them"
else
  fail "the DMA transmit's line or the byte after it is missing on the COM port" "$(tail -c 400 "$WORK/com.log" | od -c | tail -6)"
fi
expect "probe done"                    "the probe runs to its end"

# ── 6. coverage ────────────────────────────────────────────────────────────
echo ""
echo "6. line coverage of embedded-hal-nv and the board's hooks, on the board"
# The table's address and size, from the image's symbol table.
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe_read b8 "$addr" "$((16#$size))" -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  stem="$WORK/_novo/board_hal_probe_nrf5340-dk"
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

finish
