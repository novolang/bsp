#!/bin/bash
# The micro:bit package's suite: the nRF51 family's drivers and the
# embedded-hal-nv handles on the BBC micro:bit v1, run under QEMU's
# `microbit` machine.
#
#   bash tests/run.sh
#
# The board's hooks are the nRF51 family runtime's impl of ChipRuntime
# (../../runtime/startup.nv), over the GPIO, UART and TIMER drivers the
# PCA10001 uses too, which the runtime names itself; the board's
# src/bsp.nv builds the runtime's value.  embedded-hal-nv implements its
# traits for the board's handles over those hooks.  tests/board_hal_probe.nv calls every method of the
# handles, through the traits, and prints what each returned.  It is
# built with `--hci-uart=physical`, so the UART methods drive UART0,
# which QEMU connects to the machine's serial port, while the probe's
# lines go to semihosting.  This script builds it for the board, runs it
# under QEMU with bytes sent to the serial port when the probe asks for
# them, and checks:
#
#   1. the build: the handles' implementation from embedded-hal-nv, the
#      copy this package's novo.lock names; the board's HAL the nRF51
#      drivers under the family runtime's impl of ChipRuntime, in the
#      package tree; SystemInit the runtime's `@system_init`, with no C
#      beside it; the scheduler's tick on TIMER1, since the nRF51's core
#      has no SysTick, started by the impl and served by its `@isr`; the
#      vector table at address 0, and nothing that addresses the VTOR,
#      which the Cortex-M0 does not have;
#   2. every result: the levels the GPIO port drives and an idle pin
#      read through each pull, the delays against the tick counts, a
#      sleep the scheduler's tick ends, hal.adc's answer with no driver,
#      the clock sources' reports, the deadline, a read that UART0's interrupt completes, the
#      disarms and the refused second arm, and UartRx's two reads of
#      UART0;
#   3. line coverage, measured on the machine: the probe built with
#      `--cov` records each line it runs in a table in RAM, QEMU's
#      monitor saves the table once the probe is done, and every line
#      with a hook of embedded-hal-nv's module (the 38 lines the
#      handles' methods run), of the board's src/bsp.nv, of the drivers
#      and of the family runtime's startup.nv must have run, but for the
#      lines a `cov: skip` marker excuses (an erratum of a chip QEMU's
#      machine is not, the wait for a crystal it reports started);
#   4. the image's line table names embedded_hal.nv for the handles'
#      methods, so a debugger stepping into one shows the file;
#   5. the package matches a fresh import of its SVD
#      (`novo bsp import --check`; skipped when the SVD is not cached).
#
# Needs qemu-system-arm, the arm-none-eabi binutils and python3.  The
# compiler is $NOVO, or bin/novo in the repository this package sits
# in, whose scripts/ holds the coverage reader.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/board_hal_probe.nv"
# The embedded-hal-nv module this package builds against, whose trait
# bodies the handles' methods are.
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"

# own_hooked <stem>: the board's own files with a coverage hook in the
# image, src/bsp.nv and the drivers it uses, one per line.  A board whose
# hooks are its runtime's C has none.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/nrf_wdt\.nv$'
}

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
echo "  bsp-microbit — the nRF51 drivers and the embedded-hal-nv handles under QEMU"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in qemu-system-arm arm-none-eabi-nm arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_microbit_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# run_probe <elf> [table file]: the probe's output.  The bytes go to the
# serial port when the probe asks for them: 'x' (120) at `send a byte`,
# 'yz' at `send two bytes` and 'w' at `send one more byte`.  With a table
# file, the image's coverage table is saved into it once the probe is
# done.  The serial port and semihosting share QEMU's standard output.
run_probe() {
  local mon="$WORK/monitor.sock" log="$WORK/run.log"
  rm -f "$mon" "$log"
  : > "$log"
  { for want in 'send a byte' 'send two bytes' 'send one more byte'; do
      for _ in $(seq 1 80); do grep -q "^$want" "$log" && break; sleep 0.1; done
      sleep 0.2
      case "$want" in
        'send a byte') printf 'x' ;;
        'send two bytes') printf 'yz' ;;
        *) printf 'w' ;;
      esac
    done
    sleep 2; } \
    | timeout 15 qemu-system-arm -machine microbit -nographic -semihosting \
        -monitor "unix:$mon,server,nowait" -kernel "$1" > "$log" 2>&1 &
  local qemu=$!
  if [ -n "${2:-}" ]; then
    for _ in $(seq 1 60); do
      grep -q '^probe done' "$log" && break
      sleep 0.1
    done
    # The table's address and size, from the image's symbol table.
    local sym
    sym=$(arm-none-eabi-nm -S "$1" | awk '$4 == "novo_cov_bits" {print "0x" $1, "0x" $2}')
    python3 "$REPO/scripts/qemu_memsave.py" "$mon" $sym "$2"
  fi
  wait "$qemu"
  grep -v '^qemu-system-arm:' "$log"
}

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=microbit --hci-uart=physical --memory-report=none \
      -o "$WORK/probe.elf" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$WORK/probe.elf" ]; then
  pass "the probe builds for microbit"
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
  pass "the board's HAL is its src/bsp.nv and the nRF51 drivers, over the family runtime in the package tree"
else
  fail "the build did not link the drivers and the family runtime" "$(grep '^novo:' "$WORK/build.log" | head -8)"
fi
if grep -q "the family runtime's hooks are the impl of ChipRuntime for Nrf51Runtime (built by 'runtime'): 19 hooks, 6 of them overridden" "$WORK/build.log" \
   && [ ! -e "$PKG/../runtime/chip_init.c" ] \
   && ! grep -q "^tick" "$PKG/../runtime/runtime.toml"; then
  pass "the hooks are the family runtime's impl of ChipRuntime, with no chip_init.c and no tick key beside it"
else
  fail "the hooks are not the family runtime's impl" "$(grep "^novo: the family runtime" "$WORK/build.log")"
fi
if grep -qF "novo: the board's drivers: hal.gpio on NrfGpio (hal_gpio), hal.timer on NrfTimerClock (hal_timer), hal.watchdog on NrfWdt (hal_watchdog); absent hardware answers for hal.adc" "$WORK/build.log"; then
  pass "hal.gpio, hal.timer and hal.adc call the drivers the board's src/bsp.nv names"
else
  fail "the board's drivers are not the ones its src/bsp.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
syms=$(arm-none-eabi-nm "$WORK/probe.elf")
dis=$(arm-none-eabi-objdump -d "$WORK/probe.elf")
lines=$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/probe.elf" 2>/dev/null)
if grep -q " T SystemInit$" <<< "$syms" && grep -q '^startup.nv ' <<< "$lines"; then
  pass "SystemInit is the family runtime's @system_init, in startup.nv's line table"
else
  fail "SystemInit is not the novo-lang one"
fi
if grep -q " T TIMER1_IRQHandler$" <<< "$syms" && grep -q " T novo_chip_tick_start$" <<< "$syms" \
   && sed -n '/<TIMER1_IRQHandler>:/,/^$/p' <<< "$dis" | grep -q 'bl.*<novo_rt_tick_isr>' \
   && sed -n '/<SVC_Handler>:/,/^$/p' <<< "$dis" | grep -q 'bl.*<rt_port_tick_begin>' \
   && ! grep -q 'e000e010' <<< "$dis"; then
  pass "the scheduler ticks on TIMER1: the SVC starts it through the impl, its @isr calls core.rt.chip_tick, and nothing addresses SysTick"
else
  fail "the scheduler does not tick on TIMER1"
fi
if ! grep -q 'e000ed08' <<< "$dis" \
   && [ "$(arm-none-eabi-objdump -h "$WORK/probe.elf" | awk '$2 == ".isr_vector" {print $4}')" = 00000000 ]; then
  pass "the vector table is at address 0 and nothing addresses the VTOR"
else
  fail "the image moves or addresses the vector table"
fi

# ── 2. the results ─────────────────────────────────────────────────────────
echo ""
echo "2. every method, through the traits"
out=$(run_probe "$WORK/probe.elf")
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(head -24 <<< "$out")"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9]*\\)$/\\1/p" <<< "$out" | head -1; }
expect "ok"                            "UartTx.init, write_byte and write_bytes write 'ok' to UART0, on the serial port"
expect "absent pin reads=0"            "a pin the chip lacks (P1.10) reads 0"
expect "absent pin left the port alone=1" "and mode, set and toggle on it leave the port's OUT as it was"
expect "driven after set 1=1"          "GpioOut.set 1 drives led1's pin high (GPIO OUT)"
expect "driven after set 0=0"          "GpioOut.set 0 drives it low"
expect "driven after toggle=1"         "GpioOut.toggle drives it high from low"
expect "driven after second toggle=0"  "and low again"
expect "button with pull-up=1"         "GpioOut.mode 2 and get: an undriven pin reads high through the pull-up"
expect "button with pull-down=0"       "GpioOut.mode 3 and get: low through the pull-down"
expect "button as a plain input"       "GpioOut.mode 0 makes it a plain input"
ms=$(value "delay ms elapsed"); us=$(value "delay us elapsed"); sl=$(value "sleep ms elapsed")
if [ -n "$ms" ] && [ "$ms" -ge 25 ] && [ "$ms" -lt 100 ]; then
  pass "Timer.delay_ms(20) + delay_us(5000) spend ${ms} ms by Timer.ticks_ms"
else
  fail "the delays read ${ms:-nothing} ms by ticks_ms, not 25 to 99"
fi
if [ -n "$us" ] && [ "$us" -ge 25000 ] && [ "$us" -lt 100000 ]; then
  pass "and ${us} us by Timer.ticks_us, on TIMER0"
else
  fail "the delays read ${us:-nothing} us by ticks_us, not 25000 to 99999"
fi
if [ -n "$sl" ] && [ "$sl" -ge 30 ] && [ "$sl" -lt 100 ]; then
  pass "core.rt.sleep_ms(30) parks the task for ${sl} ms: the scheduler's TIMER1 tick counts time"
else
  fail "core.rt.sleep_ms(30) took ${sl:-an unknown number of} ms, not 30 to 99"
fi
expect "timer resume advances=1"       "the TIMER clock's count runs again after suspend and resume (ticks_us after a delay)"
expect "timer pins=2"                  "its pins() is 1 shifted by core.power's HFINT (1): 2"
expect "adc input 0=0"                 "hal.adc.read answers 0: the family has no ADC driver"
expect "adc input 0 mv=0"              "and so does hal.adc.read_mv"
# QEMU's machine answers every read of the CLOCK with 1: HFCLKSTAT
# then reads 1, the RC oscillator running, not 0x10001, the crystal, so
# the high-frequency report is 0; the low-frequency event reads 1.
expect "hf clock started=0"            "hal.clock.hf_started reads HFCLKSTAT, which QEMU's CLOCK answers with 1: not the crystal"
expect "lf clock started=1"            "hal.clock.lf_start and lf_started: the LFCLKSTARTED event"
expect "deadline=0"                    "AsyncDeadline.after_us_arm resolves with 0"
expect "deadline irqs=0"               "before the arm returns (deadline_irqs 0)"
expect "deadline disarm=0"             "so deadline_disarm finds nothing armed"
expect "read disarm when idle=0"       "read_disarm with nothing armed answers false"
expect "read disarm when armed=1"      "read_disarm of a read armed before a byte arrived answers true"
expect "second arm=-1"                 "a second read_arm while one is outstanding is refused with -1"
expect "read=120"                      "AsyncRead.read_arm resolves the caller's Future with the byte sent to UART0"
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
expect "spi transfer=0"                "SpiBus.transfer on a board with no SPI driver reads 0"
expect "spi read len=0"                "and SpiBus.read answers no bytes"
expect "i2c write=0"                   "I2cBus.write on a board with no I2C driver is not acknowledged"
expect "i2c read=-1"                   "I2cBus.read answers None there"
expect "i2c write_read=-1"             "and so does I2cBus.write_read"
expect "i2c write_reg=0"               "I2cBus.write_reg, the trait's body over write, is not acknowledged"
expect "i2c read_reg=-1"               "I2cBus.read_reg, the trait's body over write_read, answers None"
expect "probe done"                    "the probe runs to its end"

# ── 3. coverage ────────────────────────────────────────────────────────────
echo ""
echo "3. line coverage of embedded-hal-nv and the board's hooks, on the machine"
if (cd "$WORK" && "$NOVO" build --target=microbit --hci-uart=physical --cov --memory-report=none \
      -o "$WORK/cov.elf" "$PROBE") > "$WORK/cov.log" 2>&1; then
  stem="$WORK/_novo/board_hal_probe_microbit"
  fid=$(awk -v f="$SOURCE" '$2 == f {print $1}' "$stem.cov.files" 2>/dev/null)
  hooked=$(awk -v f="${fid:-x}" '$1 == f' "$stem.cov.lines" 2>/dev/null | wc -l)
  if [ "$hooked" = 38 ]; then
    pass "the coverage manifest names the 38 lines of embedded_hal.nv the handles run"
  else
    fail "the coverage manifest names $hooked lines of embedded_hal.nv, not 38"
  fi
  run_probe "$WORK/cov.elf" "$WORK/table.bin" > /dev/null
  mapfile -t own < <(own_hooked "$stem")
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$WORK/cov.elf" \
             "$WORK/table.bin" "$stem" "$SOURCE" "${own[@]}"); then
    pass "every line with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |' | paste -sd ',' | sed 's/,/, /g')"
  else
    fail "lines that did not run" "$cov"
  fi
else
  fail "the probe does not build with --cov" "$(tail -8 "$WORK/cov.log")"
fi

# ── 4. the line table ──────────────────────────────────────────────────────
echo ""
echo "4. the debugger's view"
# The image built with --cov, whose calls into the handles' methods the
# optimiser keeps as rows of their own.
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/cov.elf" 2>/dev/null \
         | awk '$1 == "embedded_hal.nv"' | wc -l)
if [ "$rows" -gt 0 ]; then
  pass "the line table attributes $rows rows to embedded_hal.nv"
else
  fail "the line table names no row in embedded_hal.nv"
fi

# ── 5. the import ──────────────────────────────────────────────────────────
echo ""
echo "5. the package against a fresh import"
svd=$(sed -n 's|^// bsp-import: svd=\([^ ]*\) .*|\1|p' "$PKG/src/bsp.nv")
cache="${NOVO_SVD_CACHE:-$HOME/.novo/cache/svd}"
if [ -f "$cache/$svd" ]; then
  if c=$("$NOVO" bsp import --check "$PKG" 2>&1) \
     && grep -q "diff: 0 lines added, 0 removed" <<< "$c"; then
    pass "the package matches a fresh import of $svd"
  else
    fail "the package differs from a fresh import of $svd" "$c"
  fi
else
  echo "  - $svd is not in the SVD cache; bash scripts/fetch-svd.sh $svd fetches it"
fi

finish
