#!/bin/bash
# The MPS2 AN386 package's suite: the embedded-hal-nv handles on this
# machine, run under QEMU.
#
#   bash tests/run.sh
#
# embedded-hal-nv implements its traits for the board's handles, each
# method forwarding to the board's `hal.*` hook; this machine's hooks are
# its family runtime's impl of ChipRuntime and the drivers its src/bsp.nv
# names, all in novo-lang.  tests/board_hal_probe.nv calls every method
# of the handles, through the traits, and every operation of hal.block,
# and prints what each returned.  This script builds it for the board,
# runs it under QEMU with bytes sent to the machine's UART, and checks:
#
#   1. the build takes the handles' implementation from embedded-hal-nv,
#      the copy this package's novo.lock names;
#   2. every result: the GPIO levels and pulls, the delays against the tick
#      counts, the SPI bytes read back through the PL022's loop-back, a deadline and a read completed from their interrupts on
#      the probe's own Futures, the disarms, UartRx's reads of the
#      console UART with and without a read armed, and the block
#      device's operations, with the file they leave on the host;
#   3. line coverage, measured on the machine: the probe built with
#      `--cov` records each line it runs in a table in RAM, QEMU's
#      monitor saves the table once the probe is done, and every line
#      with a hook of embedded-hal-nv's module (the 38 lines the
#      handles' methods run) and of this package's own files must have
#      run: its src/bsp.nv, the family runtime's startup.nv, and the
#      machine's GPIO, clock, SPI, UART and block drivers;
#   4. the image's line table names the drivers the handles' methods
#      reach, and lists embedded_hal.nv, so a debugger stepping into one shows the file.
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
# The watchdog's driver, cmsdk_watchdog.nv, is in the image and the
# probe does not drive it: tests/watchdog.sh measures its lines.
own_hooked() {
  awk 'NR == FNR { n[$1]++; next } ($1 in n) { print $2 }' \
    "$1.cov.lines" "$1.cov.files" | grep -v -e '/embedded_hal\.nv$' -e '/tests/' -e '/cmsdk_watchdog\.nv$'
}
# region_lines: the lines of the semihosting block driver's region
# surface (erase_size, write_size, erase, write, read and its load), which hal.block's
# region operations call and this probe does not; tests/orbit/test_novofs_qemu.sh
# runs them on this machine, where novofs mounts a region.  One line
# per hit, `<file>:<line>`.
region_lines() {
  awk '/^    fn (erase_size|write_size|erase|write|read|load)\(/ { f = 1; next } f && /^ {0,4}[^ ]/ { f = 0 } f { print FILENAME ":" NR }' \
    "$(cd "$PKG/../../blocks" && pwd)/semihost_block.nv"
}
# only_region_lines <coverage report>: whether every line the report
# lists as not run is one of region_lines.
only_region_lines() {
  local missed allowed
  missed=$(sed -n 's|^ *\(/.*\): not run$|\1|p' <<< "$1")
  allowed=$(region_lines)
  [ -n "$missed" ] || return 1
  while read -r n; do grep -qxF -- "$n" <<< "$allowed" || return 1; done <<< "$missed"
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
echo "  bsp-mps2-an386 — the embedded-hal-nv handles under QEMU"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in qemu-system-arm arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_mps2_hal_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# run_probe <elf> [table file]: the probe's output, with one byte ('x',
# 120) sent to the UART once the probe has had time to ask for it, two
# more ('yz') a second later, and one more ('w') a second and a half
# after those, while the probe waits with nothing armed.  QEMU runs in
# $WORK with no block device file there, so the probe's first block
# operation creates it.  With a table file, the image's coverage table
# is saved into it once the probe is done.
run_probe() {
  local mon="$WORK/monitor.sock" log="$WORK/run.log"
  rm -f "$mon" "$log" "$WORK/novo_block.img"
  { sleep 1.5; printf 'x'; sleep 1; printf 'yz'; sleep 1.5; printf 'w'; sleep 4; } \
    | (cd "$WORK" && exec timeout 10 qemu-system-arm -machine mps2-an386 -nographic -semihosting \
        -monitor "unix:$mon,server,nowait" -kernel "$1") > "$log" 2>&1 &
  local qemu=$!
  if [ -n "${2:-}" ]; then
    for _ in $(seq 1 90); do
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
if (cd "$WORK" && "$NOVO" build --target=mps2-an386 --memory-report=none \
      -o "$WORK/probe.elf" "$PROBE") > "$WORK/build.log" 2>&1 \
   && [ -f "$WORK/probe.elf" ]; then
  pass "the probe builds for mps2-an386"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if [ -n "$SOURCE" ] && grep -q "module(s) from embedded-hal-nv" "$WORK/build.log"; then
  pass "the build takes the handles' implementation from embedded-hal-nv ($SOURCE)"
else
  fail "the build did not assemble embedded-hal-nv" "$(grep '^novo:' "$WORK/build.log" | head -6)"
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
expect "try before any arm=-1"         "UartRx.try_read_byte before any arm turns the receiver on and finds nothing"
expect "ok"                            "UartTx.init and write_byte write to the terminal"
expect "[gpio] high"                   "GpioOut.set 1 reaches the machine's GPIO"
expect "get after set 1=1"             "GpioOut.get reads the level set"
expect "get after set 0=0"             "GpioOut.set 0 clears it"
expect "[gpio] toggle"                 "GpioOut.toggle is one toggle of the machine's GPIO"
expect "get after toggle=1"            "the toggle took the pin from low to high"
expect "input with pull-up=1"          "GpioOut.mode 2, an input with its pull-up, reads high"
expect "input with pull-down=0"        "GpioOut.mode 3, an input with its pull-down, reads low"
ms=$(value "delay ms elapsed"); us=$(value "delay us elapsed")
if [ -n "$ms" ] && [ "$ms" -ge 25 ] && [ "$ms" -lt 100 ]; then
  pass "Timer.delay_ms(20) + delay_us(5000) spend ${ms} ms by Timer.ticks_ms"
else
  fail "the delays read ${ms:-nothing} ms by ticks_ms, not 25 to 99"
fi
if [ -n "$us" ] && [ "$us" -ge 25000 ] && [ "$us" -lt 100000 ]; then
  pass "and ${us} us by Timer.ticks_us"
else
  fail "the delays read ${us:-nothing} us by ticks_us, not 25000 to 99999"
fi
expect "deadline=0"                    "AsyncDeadline.after_us_arm resolves with 0"
expect "deadline irqs=1"               "from TIMER1's interrupt (deadline_irqs 1)"
expect "deadline disarm when idle=0"   "deadline_disarm with nothing armed answers false"
expect "second deadline arm=-1"        "a second after_us_arm while one is outstanding is refused with -1"
expect "deadline disarm when armed=1"  "deadline_disarm of an armed deadline answers true"
expect "past deadline arm=0"           "after_us_arm(0) answers 0"
expect "past deadline=0"               "and resolves its Future before it returns"
expect "long deadline disarm=1"        "a deadline past TIMER1's range is armed, cut to it, and disarms"
expect "read disarm when idle=0"       "read_disarm with nothing armed answers false"
expect "read=120"                      "AsyncRead.read_arm resolves with the byte sent"
expect "read irqs=1"                   "from the UART's receive interrupt (read_irqs 1)"
expect "try with nothing waiting=-1"   "UartRx.try_read_byte answers None at once when nothing is waiting"
expect "read_byte=121"                 "UartRx.read_byte waits for the next byte on the console UART"
expect "try_read_byte=122"             "UartRx.try_read_byte answers the one after it"
expect "read second arm=-1"            "a second read_arm while one is armed is refused with -1"
expect "read second arm resolves=-1"   "and its Future resolves with -1"
expect "try while armed=-1"            "UartRx.try_read_byte answers None while a read is armed"
expect "read disarm when armed=1"      "read_disarm of an armed read answers true"
expect "read at arm=119"               "a read armed after its byte arrived completes at the arm"
expect "read irqs after=1"             "with no interrupt taken"
expect "block size=512"                "hal.block.size is 512"
expect "block count=64"                "hal.block.count is 64"
expect "block erase=0"                 "hal.block.erase_arm answers 0"
expect "block erase resolves=0"        "and resolves its Future with 0 before it returns"
expect "block byte after erase=255"    "the buffer reads the erased block's 0xFF"
expect "block write=0"                 "hal.block.write_arm answers 0"
expect "block read=0"                  "hal.block.read_arm answers 0"
expect "block first byte=90"           "the block reads back its first byte as written"
expect "block last byte=165"           "and its last"
expect "block middle byte=255"         "and the bytes not set as erased"
expect "block read past the end=-1"    "a read of block 64 is refused with -1"
expect "block read past the end resolves=-1" "and resolves its Future with -1"
expect "block write before the start=-1" "a write of block -1 is refused"
expect "block erase past the end=-1"   "an erase of block 64 is refused"
expect "block irqs=0"                  "no operation raises an interrupt"
expect "block disarm=0"                "and a disarm finds nothing outstanding"
expect "spi transfer at the slowest rate=60" "SpiBus.init below the slowest rate takes the slowest, and a transfer reads back the byte sent"
expect "spi transfer=165"              "SpiBus.transfer in mode 3 reads back the byte sent through the PL022's loop-back"
expect "spi read len=2"                "SpiBus.read answers the bytes asked for"
expect "spi read byte=255"             "each the 0xFF it clocked out"
expect "i2c write=0"                   "I2cBus.write on a board with no I2C driver is not acknowledged"
expect "i2c read=-1"                   "I2cBus.read answers None there"
expect "i2c write_read=-1"             "and so does I2cBus.write_read"
expect "i2c write_reg=0"               "I2cBus.write_reg, the trait's body over write, is not acknowledged"
expect "i2c read_reg=-1"               "I2cBus.read_reg, the trait's body over write_read, answers None"
expect "probe done"                    "the probe runs to its end"
# The file the block device left in the directory QEMU ran in: 64 blocks
# of 512 bytes, all erased but the two bytes of block 3 the probe wrote.
img="$WORK/novo_block.img"
if [ -f "$img" ] && python3 - "$img" <<'EOF'
import sys
b = open(sys.argv[1], "rb").read()
want = bytearray(b"\xff" * 32768)
want[3 * 512] = 0x5A
want[3 * 512 + 511] = 0xA5
sys.exit(0 if b == bytes(want) else 1)
EOF
then
  pass "the host's novo_block.img holds 64 erased blocks and block 3's two bytes"
else
  fail "novo_block.img is missing or does not hold what the probe wrote" "$(ls -l "$img" 2>&1)"
fi

# ── 3. coverage ────────────────────────────────────────────────────────────
echo ""
echo "3. line coverage of embedded-hal-nv and src/bsp.nv, on the machine"
if (cd "$WORK" && "$NOVO" build --target=mps2-an386 --cov --memory-report=none \
      -o "$WORK/cov.elf" "$PROBE") > "$WORK/cov.log" 2>&1; then
  stem="$WORK/_novo/board_hal_probe_mps2-an386"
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
    pass "every line with a hook ran: $(grep -c ': covered' <<< "$cov") files, $(grep ': covered' <<< "$cov" | sed -E 's|^[^:]*/([^/:]+): covered |\1 |' | paste -sd ',' | sed 's/,/, /g')"
  elif only_region_lines "$cov"; then
    pass "every line with a hook ran but the block driver's region surface, which the novofs QEMU gate runs on this machine: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |' | paste -sd ',' | sed 's/,/, /g')"
  else
    fail "lines that did not run" "$cov"
  fi
else
  fail "the probe does not build with --cov" "$(tail -8 "$WORK/cov.log")"
fi

# ── 4. the line table ──────────────────────────────────────────────────────
echo ""
echo "4. the debugger's view"
# The handles' methods forward to hal.*, which calls the machine's GPIO
# and clock drivers, in the image beside them: LLVM inlines the whole
# chain, so the instructions a debugger steps through are the drivers',
# and embedded_hal.nv keeps its place in the line table's file list.
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/probe.elf" 2>/dev/null \
         | awk '$1 == "mps2_gpio.nv" || $1 == "mps2_clock.nv" || $1 == "embedded_hal.nv"' | wc -l)
if [ "$rows" -gt 0 ]; then
  pass "the line table attributes $rows rows to the drivers and embedded_hal.nv"
else
  fail "the line table names no row in the drivers or embedded_hal.nv"
fi
raw=$(arm-none-eabi-objdump --dwarf=rawline "$WORK/probe.elf" 2>/dev/null)
if grep -qE '[[:space:]]embedded_hal\.nv$' <<< "$raw"; then
  pass "and lists embedded_hal.nv among its files"
else
  fail "the line table does not list embedded_hal.nv"
fi

finish
