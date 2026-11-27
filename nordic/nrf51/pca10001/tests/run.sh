#!/bin/bash
# The PCA10001 package's suite: the board's HAL, the nRF51 drivers in
# novo-lang, built for the nRF51822 and run on it.
#
#   bash tests/run.sh                                       # builds only
#   NOVO_BENCH_NRF51=1366:0105:<serial> bash tests/run.sh   # and the bench
#
# The board's hooks are the nRF51 family runtime's impl of ChipRuntime
# (../../runtime/startup.nv), over the GPIO, UART and TIMER drivers the
# micro:bit uses too, which the runtime names itself; the chip's
# src/chip.nv builds the runtime's value from the instances they drive
# (GPIO, UART0, TIMER0) and the UART's flow control.
# embedded-hal-nv implements its traits for the board's handles over
# those hooks.  tests/board_hal_probe.nv calls
# every method of the handles, through the traits, and prints what each
# returned.  It is built with `--hci-uart=physical`, so the UART methods
# drive UART0, which the kit routes to the J-Link's virtual COM port,
# and with `--cov`, so the image records each line it runs.  Without a
# board the suite checks:
#
#   1. the probe builds, its HAL the chip's src/chip.nv and the drivers,
#      and its handles' methods embedded-hal-nv's: the image keeps or
#      inlines each of the 19 methods the probe calls, and its coverage
#      manifest names the 26 lines of embedded_hal.nv the handles run;
#      the hooks are the family runtime's impl, and its C defines none
#      of them, with no chip_init.c and no `tick` key beside it;
#      examples/hal/blink_via_traits.nv builds for the board, its
#      Reset_Handler calls the runtime's `@system_init`, its log goes
#      over RTT, its scheduler ticks on TIMER1 rather than SysTick,
#      started by the impl and served by its `@isr`, and nothing in it
#      addresses the VTOR, which the Cortex-M0 does not have;
#   2. the image's line table names embedded_hal.nv and the drivers, so
#      a debugger stepping into one shows its file;
#   3. the chip package matches a fresh import of its SVD
#      (`novo bsp import --check`; skipped when the SVD is not cached).
#
# With NOVO_BENCH_NRF51 naming the kit's J-Link, it reads the chip's
# identification, flashes the probe (probe-rs run, which streams RTT),
# writes one byte to the COM port when the probe asks for it, two more
# when it asks again and one more after that, and checks:
#
#   4. the chip on the bench is an nRF51822 with 256 KB of flash and
#      16 KB of RAM, and its HWID names its revision;
#   5. every result: the pin levels the port drives, button 0 read
#      through each pull, the delays against the tick counts and against
#      the host's clock, a sleep the scheduler's TIMER1 tick ends,
#      hal.adc's answer with no driver, hal.block's sixteen blocks, the
#      clock sources' reports, the
#      deadline, a read that UART0's
#      interrupt completes, the disarms and the refused second arm, and
#      UartRx's two reads of UART0;
#   6. what SystemInit left, read back through the probe: MPU.
#      DISABLEINDEBUG 1 (anomaly 59, on the kit's revision code 4) and
#      HFCLKSTAT 0x00010001 (the crystal, running);
#   7. line coverage, measured on the board: the coverage table is read
#      out of the chip's RAM once the probe is done, and every line with
#      a hook of embedded-hal-nv's module, of the chip's src/chip.nv, of
#      the drivers and of the family runtime's startup.nv must have run,
#      but for the lines a `cov: skip` marker excuses (the errata of
#      other revisions).
#
# One probe-rs runs at a time on the kit's probe: the bench waits for
# any other to finish.  probe-rs at times prints nothing and attaches to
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
bench_lock NOVO_BENCH_NRF51

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/board_hal_probe.nv"
RUNTIME_C="$PKG/../runtime/hal_extern.c"
# The embedded-hal-nv module this package builds against, whose trait
# bodies the handles' methods are.
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"
CHIP=nRF51822_xxAA

# own_hooked <stem>: the board's own files with a coverage hook in the
# image, src/chip.nv and the drivers it uses, one per line.  The block
# device's driver, nrf_nvmc.nv, is in the image and the probe only
# counts its blocks: tests/flash.sh measures its lines.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" \
    | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/nrf_nvmc\.nv$' -e '/nrf_wdt\.nv$'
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
echo "  bsp-pca10001 — the nRF51 drivers and the embedded-hal-nv handles on the board"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objcopy arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_pca10001_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/probe.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=pca10001 --hci-uart=physical --cov \
      --memory-report=none -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$ELF" ]; then
  pass "the probe builds for pca10001"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if [ -n "$SOURCE" ] && grep -q "module(s) from embedded-hal-nv" "$WORK/build.log"; then
  pass "the build takes the handles' implementation from embedded-hal-nv ($SOURCE)"
else
  fail "the build did not assemble embedded-hal-nv" "$(grep '^novo:' "$WORK/build.log" | head -6)"
fi
if grep -q "the impl's serial_interrupt is the handler of UART0" "$WORK/build.log" \
   && ! grep -qE "nrf(51)?_hal" "$WORK/build.log" \
   && grep -q "nrf_uart (" "$WORK/build.log" && grep -q "nrf_gpio" "$WORK/build.log" \
   && grep -q "nrf_timer_clock" "$WORK/build.log" \
   && grep -q "linking family runtime .*/nordic/nrf51/runtime (runtime_contract 1)" "$WORK/build.log"; then
  pass "the board's HAL is its chip's src/chip.nv and the nRF51 drivers, over the family runtime in the package tree"
else
  fail "the build did not link the drivers and the family runtime" "$(grep '^novo:' "$WORK/build.log" | head -8)"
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
stem="$WORK/_novo/board_hal_probe_pca10001"
fid=$(awk -v f="$SOURCE" '$2 == f {print $1}' "$stem.cov.files" 2>/dev/null)
hooked=$(awk -v f="${fid:-x}" '$1 == f' "$stem.cov.lines" 2>/dev/null | wc -l)
if [ "$hooked" = 26 ]; then
  pass "the coverage manifest names the 26 lines of embedded_hal.nv the handles run"
else
  fail "the coverage manifest names $hooked lines of embedded_hal.nv, not 26"
fi
# Each hook is the family runtime's impl over the drivers: its
# line-table rows are in startup.nv and the drivers' files, the C
# defines none of them, and nothing beside the impl names the tick.
rows_hal=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null \
             | awk '$1 == "startup.nv" || $1 == "nrf_uart.nv" || $1 == "nrf_gpio.nv" || $1 == "nrf_timer_clock.nv"' | wc -l)
if [ "$rows_hal" -gt 0 ] && [ ! -e "$RUNTIME_C" ] \
   && grep -q "the family runtime's hooks are the impl of ChipRuntime for Nrf51Runtime (built by 'runtime'): 19 hooks, 6 of them overridden" "$WORK/build.log" \
   && [ ! -e "$PKG/../runtime/chip_init.c" ] && ! grep -q "^tick" "$PKG/../runtime/runtime.toml"; then
  pass "the hooks are the family runtime's impl of ChipRuntime over the drivers ($rows_hal line-table rows), and the family runtime has no C file"
else
  fail "the hooks are not the family runtime's impl" "rows=$rows_hal; $(grep "^novo: the family runtime" "$WORK/build.log")"
fi
if grep -qF "novo: the board's drivers: hal.gpio on NrfGpio (hal_gpio), hal.timer on NrfTimerClock (hal_timer), hal.watchdog on NrfWdt (hal_watchdog), hal.block on NrfNvmc (hal_block); absent hardware answers for hal.adc" "$WORK/build.log"; then
  pass "hal.gpio, hal.timer, hal.block and hal.adc call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
if (cd "$WORK" && "$NOVO" build --target=pca10001 --memory-report=none \
      -o "$WORK/blink_via_traits.elf" "$REPO/examples/hal/blink_via_traits.nv") \
      > "$WORK/bvt.log" 2>&1 && [ -f "$WORK/blink_via_traits.elf" ]; then
  arm-none-eabi-objcopy -O binary "$WORK/blink_via_traits.elf" "$WORK/bvt.bin"
  pass "examples/hal/blink_via_traits.nv builds for pca10001 ($(stat -c %s "$WORK/bvt.bin") bytes)"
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
# The scheduler's tick: the core has no SysTick, so the SVC that starts
# the first task starts TIMER1 (rt_port_tick_begin) and writes no
# SYST_CSR, and TIMER1's handler is the runtime's.
bdis=$(arm-none-eabi-objdump -d "$WORK/blink_via_traits.elf")
if grep -q " T TIMER1_IRQHandler$" <<< "$bsyms" && grep -q " T novo_chip_tick_start$" <<< "$bsyms" \
   && sed -n '/<TIMER1_IRQHandler>:/,/^$/p' <<< "$bdis" | grep -q 'bl.*<novo_rt_tick_isr>' \
   && sed -n '/<SVC_Handler>:/,/^$/p' <<< "$bdis" | grep -q 'bl.*<rt_port_tick_begin>' \
   && ! grep -q 'e000e010' <<< "$bdis"; then
  pass "the scheduler ticks on TIMER1: the SVC starts it through the impl, its @isr calls core.rt.chip_tick, and nothing addresses SysTick"
else
  fail "the scheduler does not tick on TIMER1"
fi
# The Cortex-M0 has no VTOR (0xE000ED08): the vector table stays at 0.
if ! grep -q 'e000ed08' <<< "$bdis" \
   && [ "$(arm-none-eabi-objdump -h "$WORK/blink_via_traits.elf" | awk '$2 == ".isr_vector" {print $4}')" = 00000000 ]; then
  pass "the vector table is at address 0 and nothing addresses the VTOR"
else
  fail "the image moves or addresses the vector table"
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
if [ -z "${NOVO_BENCH_NRF51:-}" ]; then
  skip "NOVO_BENCH_NRF51 is unset; set it to the kit's J-Link (1366:0105:<serial>) to run sections 4 to 7"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_NRF51 is set and probe-rs is not installed"
  finish
fi
# The kit's J-Link offers one serial interface, wired to UART0's pins
# (TXD P0.09, RXD P0.11, RTS P0.08, CTS P0.10).
COM="/dev/serial/by-id/usb-SEGGER_J-Link_${NOVO_BENCH_NRF51##*:}-if00"
if [ ! -e "$COM" ]; then
  fail "no virtual COM port at $COM"
  finish
fi
wait_probe() {
  while grep -qF -- "$NOVO_BENCH_NRF51" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
# probe_read <args>: probe-rs read, run again when it fails.
probe_read() {
  local try
  for try in 1 2 3 4; do
    wait_probe
    timeout 20 probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_NRF51" "$@" && return 0
    sleep 2
  done
  return 1
}
# An early nRF51 has no FICR.INFO block (it reads all ones), so the
# chip is told by its sizes and its HWID: FICR.CODEPAGESIZE and CODESIZE
# (0x10000010) give the flash, NUMRAMBLOCK and SIZERAMBLOCKS (0x10000034)
# the RAM, and the low half of FICR.CONFIGID (0x1000005C) the HWID, which
# Nordic's compatibility matrix maps to a build code and an IC revision.
read -r _ pg npg < <(probe_read b32 0x10000010 2 2>/dev/null | tail -1)
read -r _ nram szram < <(probe_read b32 0x10000034 2 2>/dev/null | tail -1)
cfg=$(probe_read b32 0x1000005C 1 2>/dev/null | awk '{print $2}' | tail -1)
hwid=$(( 16#${cfg:-0} & 0xFFFF ))
case "$hwid" in
  $((0x001D))) rev="QFAA CA/C0, IC revision 1" ;;
  $((0x002A))) rev="QFAA FA0, IC revision 2" ;;
  $((0x0044))) rev="QFAA GC0, IC revision 2" ;;
  $((0x003C))) rev="QFAA G0, IC revision 2" ;;
  $((0x0057))) rev="QFAA G2, IC revision 2" ;;
  $((0x0058))) rev="QFAA G3, IC revision 2" ;;
  $((0x0072))) rev="QFAA H0, IC revision 3" ;;
  *) rev="a HWID this suite does not map" ;;
esac
if [ -n "${pg:-}" ] && [ -n "${npg:-}" ] && [ $(( 16#$pg * 16#$npg )) = 262144 ] \
   && [ -n "${nram:-}" ] && [ -n "${szram:-}" ] && [ $(( 16#$nram * 16#$szram )) = 16384 ]; then
  pass "the probe reports an nRF51822 with 256 KB of flash and 16 KB of RAM, HWID 0x$(printf %04X "$hwid"): $rev"
else
  fail "the probe does not report an nRF51822 of 256 KB and 16 KB (CODEPAGESIZE 0x${pg:-unread}, CODESIZE 0x${npg:-unread}, NUMRAMBLOCK 0x${nram:-unread}, SIZERAMBLOCKS 0x${szram:-unread})"
  finish
fi

# ── 5. the bench ───────────────────────────────────────────────────────────
echo ""
echo "5. every method, on the kit"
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
    timeout 40 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_NRF51" "$ELF" \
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
if grep -aq '^ok' "$WORK/com.log"; then
  pass "UartTx.init, write_byte and write_bytes write 'ok' to UART0, read on the COM port"
else
  fail "no 'ok' on the COM port" "$(od -c "$WORK/com.log" | head -3)"
fi
expect "absent pin reads=0"            "a pin the chip lacks (P1.10) reads 0"
expect "absent pin left the port alone=1" "and mode, set and toggle on it leave the port's OUT as it was"
expect "driven after set 1=1"          "GpioOut.set 1 drives LED0's pin high (GPIO OUT)"
expect "driven after set 0=0"          "GpioOut.set 0 drives it low"
expect "driven after toggle=1"         "GpioOut.toggle drives it high from low"
expect "driven after second toggle=0"  "and low again"
expect "button with pull-up=1"         "GpioOut.mode 2 and get: an idle button 0 reads high through the pull-up"
expect "button with pull-down=0"       "GpioOut.mode 3 and get: low through the pull-down"
expect "button as a plain input"       "GpioOut.mode 0 makes it a plain input"
value() { sed -n "s/^$1=\\(-\\?[0-9]*\\)$/\\1/p" <<< "$out" | head -1; }
ms=$(value "delay ms elapsed"); us=$(value "delay us elapsed"); sl=$(value "sleep ms elapsed")
if [ -n "$ms" ] && [ "$ms" -ge 25 ] && [ "$ms" -lt 27 ]; then
  pass "Timer.delay_ms(20) + delay_us(5000) spend ${ms} ms by Timer.ticks_ms"
else
  fail "the delays read ${ms:-nothing} ms by ticks_ms, not 25 or 26"
fi
if [ -n "$us" ] && [ "$us" -ge 25000 ] && [ "$us" -lt 26000 ]; then
  pass "and ${us} us by Timer.ticks_us, on TIMER0"
else
  fail "the delays read ${us:-nothing} us by ticks_us, not 25000 to 25999"
fi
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
  pass "Timer.delay_ms(2000) takes ${wall} s by the host's clock, so TIMER0 counts microseconds"
else
  fail "Timer.delay_ms(2000) took ${wall:-an unknown time} s by the host's clock, not 1.8 to 2.3"
fi
if [ -n "$sl" ] && [ "$sl" -ge 30 ] && [ "$sl" -lt 35 ]; then
  pass "core.rt.sleep_ms(30) parks the task for ${sl} ms: the scheduler's TIMER1 tick counts time"
else
  fail "core.rt.sleep_ms(30) took ${sl:-an unknown number of} ms, not 30 to 34"
fi
expect "adc input 0=0"                 "hal.adc.read answers 0: the family has no ADC driver"
expect "adc input 0 mv=0"              "and so does hal.adc.read_mv"
expect "block count=16"                "hal.block counts the sixteen blocks of the board's reserved region, through the NVMC driver"
expect "hf clock started=1"            "hal.clock.hf_started: HFCLKSTAT reports the crystal SystemInit started, running"
expect "lf clock started=1"            "hal.clock.lf_start and lf_started: the LFRC starts and its event is set"
expect "deadline=0"                    "AsyncDeadline.after_us_arm resolves with 0"
expect "deadline irqs=0"               "before the arm returns (deadline_irqs 0)"
expect "deadline disarm=0"             "so deadline_disarm finds nothing armed"
expect "read disarm when idle=0"       "read_disarm with nothing armed answers false"
expect "read disarm when armed=1"      "read_disarm of a read armed before a byte arrived answers true"
expect "second arm=-1"                 "a second read_arm while one is outstanding is refused with -1"
if [ -n "$SENT" ]; then
  expect "read=120"                    "AsyncRead.read_arm resolves the caller's Future with the byte sent to UART0"
else
  fail "the probe never asked for a byte"
fi
expect "read irqs=1"                   "from UART0's receive interrupt (read_irqs 1)"
expect "try with nothing waiting=-1"   "UartRx.try_read_byte answers None at once when nothing is waiting"
expect "read_byte=121"                 "UartRx.read_byte waits for the next byte on UART0"
expect "try_read_byte=122"             "UartRx.try_read_byte answers the one after it"
expect "hal read_byte=119"             "hal.uart.read_byte, the board's hook, waits for a byte on UART0"
expect "dma bytes=285"                 "the DMA transmit's Bytes value is 285 bytes, more than one transfer"
expect "dma=0"                         "hal.uart.dma_tx_start starts the transmit"
expect "dma second=0"                  "a second transmit while one runs completes too, as the transmit is done before the call returns"
expect "dma second resolved=0"         "and its Future resolves with 0"
expect "dma done=0"                    "the transmit's Future resolves with 0 when the last byte has gone"
expect "dma empty=0"                   "an empty transmit answers 0"
expect "dma empty resolved=0"          "and resolves its Future at once"
# The second transmit completes too, so its `x` precedes the `!`.
if grep -aq '^dma 0123456789.*456789$' "$WORK/com.log" && grep -aq '^x!$' "$WORK/com.log"; then
  pass "the transmit's 285 bytes reach the COM port a byte at a time, then the second transmit's byte and the one written after it"
else
  fail "the DMA transmit's line or the byte after it is missing on the COM port" "$(tail -c 400 "$WORK/com.log" | od -c | tail -6)"
fi
expect "probe done"                    "the probe runs to its end"

# ── 6. what SystemInit left ────────────────────────────────────────────────
echo ""
echo "6. what SystemInit left, read back"
# read32 <address>: one word through the probe, as hex digits.
read32() { probe_read b32 "$1" 1 2>/dev/null | awk '{print $2}' | tail -1; }
dis=$(read32 0x40000608)
if [ -n "$dis" ] && [ $((16#$dis)) = 1 ]; then
  pass "MPU.DISABLEINDEBUG reads 1, Disabled (anomaly 59, on revision codes 2 and 4)"
else
  fail "MPU.DISABLEINDEBUG reads ${dis:-nothing}, not 1"
fi
stat=$(read32 0x4000040C)
if [ -n "$stat" ] && [ $((16#$stat)) = $((0x00010001)) ]; then
  pass "HFCLKSTAT reads 0x00010001: the core runs from the crystal SystemInit started"
else
  fail "HFCLKSTAT reads ${stat:-nothing}, not 0x00010001"
fi

# ── 7. coverage ────────────────────────────────────────────────────────────
echo ""
echo "7. line coverage of embedded-hal-nv and the board's hooks, on the board"
# The table's address and size, from the image's symbol table.
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe_read b8 "$addr" "$((16#$size))" -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  stem="$WORK/_novo/board_hal_probe_pca10001"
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
