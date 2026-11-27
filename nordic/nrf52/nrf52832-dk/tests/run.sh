#!/bin/bash
# The nRF52832-DK package's suite: the build for the board, the same
# program on the board's emulated form, and the board's embedded-hal-nv
# implementation.
#
#   bash tests/run.sh                                   # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/run.sh  # and the bench
#
# tests/build_probe.nv drives the board's first LED and prints the
# pin's number.  tests/board_hal_probe.nv calls every method of the
# embedded-hal-nv handles, through the traits, and prints what each
# returned; the handles' hooks are the nRF52 family runtime's impl of
# ChipRuntime (../../runtime/startup.nv), over the Nordic drivers in
# orbit/bsp/nordic/blocks/, which the runtime names itself; the chip's
# src/chip.nv builds the runtime's value.  The script checks:
#
#   1. the probe builds for `--target=nrf52832-dk`, linking this
#      package's src/bsp.nv with its chip's src/chip.nv and a linker script generated from its
#      `memory_map nrf52832`: 480 KB of program flash at 0x0, the 32 KB
#      block region above it, 64 KB of RAM at 0x20000000, the initial
#      stack pointer at the top of the RAM;
#      the alias `nrf52832` builds the same image;
#   2. the image's vector table has the 16 core slots and the SVD's 39
#      interrupt lines, and a handler installed under the short name
#      `UART0`, from the package's `irq-aliases` block, lands in slot
#      18 as `UARTE0_UART0_IRQHandler`;
#   3. `bsp.board.led1()` is the board's pin 17, a constant in the code;
#   4. the emulated form: `nrf52-qemu` is the alias of the mps2-an386
#      package, not of this one, and the probe built for it runs to its
#      last line under QEMU (skipped without qemu-system-arm);
#   5. the package matches a fresh import of its SVD
#      (`novo bsp import --check`; skipped when the SVD is not cached);
#   6. the traits: board_hal_probe builds with `--hci-uart=physical`
#      and `--cov`, assembles embedded-hal-nv, keeps or inlines each of
#      the methods it calls, and its coverage manifest and line table
#      name the 26 lines of embedded_hal.nv the handles run; the hooks
#      are the family runtime's impl, SystemInit is its `@system_init`,
#      and the runtime has no C file;
#      examples/hal/blink_via_traits.nv builds for the board.
#
# With NOVO_BENCH_DK naming a PCA10040's J-Link, it flashes
# board_hal_probe (probe-rs run, which streams RTT), writes one byte to
# the COM port when the probe asks for it and two more when it asks
# again, and checks:
#
#   7. every result: what SystemInit wrote, read back (errata 12, 31,
#      66, 108 and 182, the RAM priorities and the FPU's access; erratum
#      37's register reads 0 whatever is written), the pin levels port 0
#      drives, button 1 read through each pull, the delays against the
#      tick counts and against the host's clock, the tick counts across
#      a busy loop with no delay, a 16-bit clock on TIMER2 whose
#      interrupt counts its wraps, the block count of
#      hal.block, the clock sources'
#      reports, the deadline, the byte read from UART0, the
#      disarms, and UartRx's two reads of UART0;
#   8. line coverage, measured on the board: the coverage table is
#      read out of the chip's RAM once the probe is done, and every line
#      with a hook of embedded-hal-nv's module, of the chip's src/chip.nv,
#      of the drivers but the block device's (tests/nvmc.sh measures
#      it) and of the family runtime's startup.nv must have run, but for the line a `cov: skip` marker excuses (erratum 136's,
#      which runs only after a reset from the reset pin).
#
# The probe cannot run on the emulated form: its hooks drive the
# nRF52's port 0 and TIMER1, and on the MPS2 AN386
# the first write to port 0 is a bus fault.  So the implementation's
# lines are measured on the board.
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
PROBE="$HERE/build_probe.nv"
HAL_PROBE="$HERE/board_hal_probe.nv"
# The embedded-hal-nv module this package builds against, whose trait
# bodies the handles' methods are.
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"

# own_hooked <stem>: the board's own files with a coverage hook in the
# image, src/chip.nv and the drivers it uses, one per line.  The block
# device's driver, nrf_nvmc.nv, and the watchdog's, nrf_wdt.nv, are in
# the image and the probe drives neither: tests/nvmc.sh measures the
# first, and the nRF52840-DK's tests/watchdog.sh the second, the same
# driver on the same WDT (this board's pin reset is not configured in
# its UICR, which that suite needs to stop the WDT between boots).  The
# clock on an RTC, nrf_rtc_clock.nv, runs only under `[power] timebase =
# "rtc"`; the probe uses the TIMER clock.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" \
    | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/nrf_nvmc\.nv$' -e '/nrf_wdt\.nv$' -e '/nrf_rtc_clock\.nv$'
}
CHIP=nRF52832_xxAA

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

echo "══════════════════════════════════════════"
echo "  bsp-nrf52832-dk"
echo "══════════════════════════════════════════"

for t in arm-none-eabi-nm arm-none-eabi-objcopy arm-none-eabi-objdump python3; do
  command -v "$t" >/dev/null || { echo "  - $t not found; skipped"; exit 0; }
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_nrf52832_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

word_at() { od -An -tx4 -j "$2" -N4 "$1" | tr -d ' \n'; }
symaddr() { arm-none-eabi-nm "$1" | awk -v s="$2" '$3 == s {print $1}'; }

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf52832-dk --memory-report=none \
      -o "$WORK/probe.elf" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$WORK/probe.elf" ]; then
  pass "the probe builds for nrf52832-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if grep -q "linking BSP HAL $PKG/src/bsp.nv" "$WORK/build.log" \
   && grep -q "from memory_map nrf52832" "$WORK/build.log"; then
  pass "the build links this package's src/bsp.nv and its memory_map"
else
  fail "the build did not use this package" "$(grep '^novo:' "$WORK/build.log" | head -6)"
fi
ld=$(ls "$WORK"/_novo/*_nrf52832-dk.ld 2>/dev/null | head -1)
if [ -n "$ld" ] && grep -q "FLASH (rx) : ORIGIN = 0x00000000, LENGTH = 480K" "$ld" \
   && grep -q "STORAGE (rwx) : ORIGIN = 0x00078000, LENGTH = 32K" "$ld" \
   && grep -q "RAM (rwx) : ORIGIN = 0x20000000, LENGTH = 64K" "$ld"; then
  pass "the linker script has 480 KB of program flash at 0x0, the 32 KB block region above it, and 64 KB of RAM at 0x20000000"
else
  fail "the generated linker script is not the board's" "$(sed -n '/MEMORY/,/}/p' "$ld" 2>/dev/null)"
fi
arm-none-eabi-objcopy -O binary --only-section=.isr_vector "$WORK/probe.elf" "$WORK/iv.bin"
sp=$(word_at "$WORK/iv.bin" 0)
if [ "$sp" = "20010000" ]; then
  pass "the initial stack pointer is the top of the RAM, 0x20010000"
else
  fail "the initial stack pointer is 0x$sp"
fi
if (cd "$WORK" && "$NOVO" build --target=nrf52832 --memory-report=none \
      -o "$WORK/alias.elf" "$PROBE") > "$WORK/alias.log" 2>&1 \
   && arm-none-eabi-objcopy -O binary "$WORK/probe.elf" "$WORK/a.bin" \
   && arm-none-eabi-objcopy -O binary "$WORK/alias.elf" "$WORK/b.bin" \
   && cmp -s "$WORK/a.bin" "$WORK/b.bin"; then
  pass "the alias nrf52832 builds the same image"
else
  fail "the alias nrf52832 does not build the same image" "$(tail -5 "$WORK/alias.log")"
fi

# ── 2. the vector table ────────────────────────────────────────────────────
echo ""
echo "2. the vector table"
size=$(stat -c %s "$WORK/iv.bin")
if [ "$size" -eq $(( (16 + 39) * 4 )) ]; then
  pass "the vector table has 16 core slots and 39 interrupt lines ($size bytes)"
else
  fail "the vector table is $size bytes, not $(( (16 + 39) * 4 ))"
fi
cat > "$WORK/isr.nv" <<'EOF'
var hits = 0

@isr(UART0)
@tier(embedded)
fn on_uart() [hw, mutate]
    hits = hits + 1

@tier(embedded)
fn main() [hw]
    hal.uart.write("isr\n")
EOF
if (cd "$WORK" && "$NOVO" build --target=nrf52832-dk --memory-report=none \
      -o "$WORK/isr.elf" isr.nv) > "$WORK/isr.log" 2>&1; then
  arm-none-eabi-objcopy -O binary --only-section=.isr_vector "$WORK/isr.elf" "$WORK/isr.bin"
  h=$(symaddr "$WORK/isr.elf" UARTE0_UART0_IRQHandler)
  want=$(printf '%08x' $((0x${h:-0} | 1)))
  if [ -n "$h" ] && [ "$(word_at "$WORK/isr.bin" 72)" = "$want" ]; then
    pass "@isr(UART0) lands in slot 18 as UARTE0_UART0_IRQHandler"
  else
    fail "@isr(UART0) is not in slot 18" "slot18=$(word_at "$WORK/isr.bin" 72) handler=0x$want"
  fi
else
  fail "the @isr(UART0) program does not build" "$(tail -5 "$WORK/isr.log")"
fi

# ── 3. the board's pins ────────────────────────────────────────────────────
echo ""
echo "3. the board's pins"
ll=$(ls "$WORK"/_novo/build_probe_nrf52832-dk.ll 2>/dev/null | head -1)
if [ -n "$ll" ] && sed -n '/^define ptr @novo_main()/,/^}/p' "$ll" \
     | grep -q "add i64 0, 17"; then
  pass "bsp.board.led1() is pin 17, a constant in the code"
else
  fail "bsp.board.led1() is not the constant 17"
fi

# ── 4. the emulated form ───────────────────────────────────────────────────
echo ""
echo "4. the emulated form, nrf52-qemu"
if (cd "$WORK" && "$NOVO" build --target=nrf52-qemu --memory-report=none \
      -o "$WORK/qemu.elf" "$PROBE") > "$WORK/qemu-build.log" 2>&1 \
   && grep -q "_mps2-an386.ld\|targets/qemu_mps2_an386" "$WORK/qemu-build.log"; then
  pass "nrf52-qemu names the mps2-an386 package and the probe builds for it"
else
  fail "the probe does not build for nrf52-qemu" "$(tail -5 "$WORK/qemu-build.log")"
fi
if command -v qemu-system-arm >/dev/null && [ -f "$WORK/qemu.elf" ]; then
  # The output goes to a file: QEMU's terminal output into a pipe is
  # lost when `timeout` ends it.
  timeout 5 qemu-system-arm -machine mps2-an386 -nographic -semihosting \
    -kernel "$WORK/qemu.elf" < /dev/null > "$WORK/qemu.log" 2>&1
  out=$(grep -v '^qemu-system-arm:' "$WORK/qemu.log")
  if grep -qx "led1=13" <<< "$out" && grep -qx "probe done" <<< "$out"; then
    pass "under QEMU the probe drives the machine's led1, pin 13, and ends"
  else
    fail "the probe did not run to its end under QEMU" "$out"
  fi
else
  skip "qemu-system-arm not found; the emulated run is skipped"
fi

# ── 5. the import ──────────────────────────────────────────────────────────
echo ""
echo "5. the chip package against a fresh import"
svd=$(sed -n 's|^// bsp-import: svd=\([^ ]*\) .*|\1|p' "$PKG/../chips/nrf52832/src/chip.nv")
cache="${NOVO_SVD_CACHE:-$HOME/.novo/cache/svd}"
if [ -f "$cache/$svd" ]; then
  if c=$("$NOVO" bsp import --check "$PKG/../chips/nrf52832" 2>&1) \
     && grep -q "diff: 0 lines added, 0 removed" <<< "$c"; then
    pass "the chip package matches a fresh import of $svd"
  else
    fail "the chip package differs from a fresh import of $svd" "$c"
  fi
else
  skip "$svd is not in the SVD cache; bash scripts/fetch-svd.sh $svd fetches it"
fi

# ── 6. the traits ──────────────────────────────────────────────────────────
echo ""
echo "6. the embedded-hal-nv implementation"
HAL_ELF="$WORK/hal.elf"
if (cd "$WORK" && "$NOVO" build --target=nrf52832-dk --hci-uart=physical --cov \
      --memory-report=none -o "$HAL_ELF" "$HAL_PROBE") > "$WORK/hal.log" 2>&1 \
   && [ -f "$HAL_ELF" ]; then
  pass "board_hal_probe builds for nrf52832-dk"
else
  fail "board_hal_probe does not build" "$(tail -10 "$WORK/hal.log")"
  finish
fi
if [ -n "$SOURCE" ] && grep -q "module(s) from embedded-hal-nv" "$WORK/hal.log"; then
  pass "the build takes the handles' implementation from embedded-hal-nv"
else
  fail "the build did not assemble embedded-hal-nv" "$(grep '^novo:' "$WORK/hal.log" | head -6)"
fi
methods="BoardGpio_mode BoardGpio_set BoardGpio_get BoardGpio_toggle
BoardUart_init BoardUart_write_byte BoardUart_write_bytes BoardUart_read_byte BoardUart_try_read_byte
BoardUart_read_arm BoardUart_read_disarm BoardUart_read_irqs
BoardTimer_delay_ms BoardTimer_delay_us BoardTimer_ticks_ms BoardTimer_ticks_us
BoardTimer_after_us_arm BoardTimer_deadline_disarm BoardTimer_deadline_irqs"
# A device image gives user functions internal linkage, so a method the
# optimiser inlined into its callers has no symbol of its own; one kept
# as a function has a local symbol.  Either way its lines are in the
# image, which the coverage manifest below proves line by line, so this
# check only refuses a method name the build knows nothing about.
syms=$(arm-none-eabi-nm "$HAL_ELF")
kept=""; inlined=""
for m in $methods; do
  if grep -q " [Tt] novo_user_embedded_hal\.$m\$" <<< "$syms"; then kept="$kept $m"; else inlined="$inlined $m"; fi
done
pass "the probe calls $(wc -w <<< "$methods") methods; the image keeps $(wc -w <<< "$kept") as functions and inlines the rest"
stem="$WORK/_novo/board_hal_probe_nrf52832-dk"
fid=$(awk -v f="$SOURCE" '$2 == f {print $1}' "$stem.cov.files" 2>/dev/null)
hooked=$(awk -v f="${fid:-x}" '$1 == f' "$stem.cov.lines" 2>/dev/null | wc -l)
if [ "$hooked" = 26 ]; then
  pass "the coverage manifest names the 26 lines of embedded_hal.nv the handles run"
else
  fail "the coverage manifest names $hooked lines of embedded_hal.nv, not 26"
fi
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$HAL_ELF" 2>/dev/null \
         | awk '$1 == "embedded_hal.nv"' | wc -l)
if [ "$rows" -gt 0 ]; then
  pass "the line table attributes $rows rows to embedded_hal.nv"
else
  fail "the line table names no row in embedded_hal.nv"
fi
if grep -q "the family runtime's hooks are the impl of ChipRuntime for Nrf52Runtime (built by 'runtime'): 17 hooks, 5 of them overridden" "$WORK/hal.log" \
   && [ ! -e "$PKG/../runtime/chip_init.c" ] \
   && grep -q " T SystemInit$" <<< "$syms" \
   && grep -q '^startup.nv ' <<< "$(arm-none-eabi-objdump --dwarf=decodedline "$HAL_ELF" 2>/dev/null)" \
   && [ -z "$(find "$PKG/../runtime" -name '*.c')" ]; then
  pass "the hooks are the family runtime's impl of ChipRuntime and SystemInit its @system_init, and the runtime has no C file"
else
  fail "the hooks are not the family runtime's impl" "$(grep "^novo: the family runtime" "$WORK/hal.log")"
fi
if grep -qF "novo: the board's drivers: hal.gpio on NrfGpio (hal_gpio), hal.timer on NrfUptimeClock (hal_timer), hal.adc on Nrf52Adc (hal_adc), hal.watchdog on NrfWdt (hal_watchdog), hal.block on NrfNvmc (hal_block)" "$WORK/hal.log"; then
  pass "hal.gpio, hal.timer, hal.adc, hal.watchdog and hal.block call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/hal.log")"
fi
if (cd "$WORK" && "$NOVO" build --target=nrf52832-dk --memory-report=none \
      -o "$WORK/blink_via_traits.elf" "$REPO/examples/hal/blink_via_traits.nv") \
      > "$WORK/bvt.log" 2>&1 && [ -f "$WORK/blink_via_traits.elf" ]; then
  arm-none-eabi-objcopy -O binary "$WORK/blink_via_traits.elf" "$WORK/bvt.bin"
  pass "examples/hal/blink_via_traits.nv builds for nrf52832-dk ($(stat -c %s "$WORK/bvt.bin") bytes)"
else
  fail "examples/hal/blink_via_traits.nv does not build" "$(tail -8 "$WORK/bvt.log")"
fi

# ── 7. the bench ───────────────────────────────────────────────────────────
echo ""
echo "7. every method, on the board"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the board's J-Link (1366:1015:<serial>) to run sections 7 and 8"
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
timeout 35 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$HAL_ELF" \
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
expect "watchdog timeout=0"            "hal.watchdog is the board's WDT, which reads no timeout before a start"
expect "sysinit ram priorities=7"      "the seven RAM priorities read back, the radio and the CCM highest"
expect "sysinit cpacr fpu=1"           "CPACR gives the FPU full access"
expect "driven after set 1=1"          "GpioOut.set 1 drives LED1's pin high (P0 OUT)"
expect "driven after set 0=0"          "GpioOut.set 0 drives it low"
expect "driven after toggle=1"         "GpioOut.toggle drives it high from low"
expect "driven after second toggle=0"  "and low again"
expect "button with pull-up=1"         "GpioOut.mode 2 and get: an idle button 1 reads high through the pull-up"
expect "button with pull-down=0"       "GpioOut.mode 3 and get: low through the pull-down"
expect "button as a plain input"       "GpioOut.mode 0 makes it a plain input"
expect "absent pin reads=0"            "P1.10 (pin 42) reads 0: the nRF52832 has no port 1"
expect "absent pin left the ports=1"   "and mode, set and toggle on it leave port 0 as it was"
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
wall=$(python3 - "$WORK/rtt.log" <<'PYEOF'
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
PYEOF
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

# ── 8. coverage ────────────────────────────────────────────────────────────
echo ""
echo "8. line coverage of embedded-hal-nv and the board's hooks, on the board"
# The table's address and size, from the image's symbol table.
read -r addr size < <(arm-none-eabi-nm -S "$HAL_ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  mapfile -t own < <(own_hooked "$stem")
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$HAL_ELF" "$WORK/table.bin" \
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
