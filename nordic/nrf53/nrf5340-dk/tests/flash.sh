#!/bin/bash
# The nRF5340-DK (application core)'s block device: its driver for the chip's own
# flash, orbit/bsp/nordic/blocks/nrf53_nvmc.nv, which the board names with `@hal(block)`
# on the reserved region its manifest states.
#
#   bash tests/flash.sh                                          # builds only
#   NOVO_BENCH_NRF53=1366:1065:<serial> bash tests/flash.sh   # and the bench
#
# Without a board the suite checks the build and the region:
#
#   1. the probe, tests/flash_probe.nv, builds with `--cov`; the
#      manifest's `block_region` is 0xF8000 for 0x8000 bytes, the top 32 KB of the application core's flash; the image reserves
#      that range as `.bss_storage`, a section with no contents, so
#      flashing does not write it; the image's hal.block is the driver;
#   2. every part of the image that is written to flash ends below the
#      region, and the linker script's FLASH region stops where it
#      starts, so the linker refuses an image that would grow into it.
#
# With NOVO_BENCH_NRF53 naming the board's probe, it runs the probe and
# checks:
#
#   3. the driver's erase size (4096 bytes) and write granularity
#      (4 bytes); the region's first erase unit erased reads 0xFF
#      in every byte; a pattern written reads back; a second write that clears more bits of the same words reads back, the bits the first cleared staying clear;
#      a write that would set a bit is refused and changes nothing; an
#      erase not at a unit's start, a write not on a write unit, and an
#      erase or write outside the region are refused, each by its name;
#      a block erased, written and read back through `hal.block`; the
#      blocks outside the device refused; a region that does not start
#      on an erase unit, or runs past the flash, holds no block;
#   4. every line of the driver with a coverage hook ran, but for a line
#      a `cov: skip` marker excuses with its reason;
#   5. the bytes the probe left at the region's start, read through the
#      debug probe, are the pattern, and the rest of the unit reads 0xFF;
#   6. blink, flashed last, leaves those bytes as they were, through a
#      new image and a reset, and its LED pin reads toggling through the
#      probe.
#
# One probe-rs runs at a time on the board's probe: each call waits for
# any other on the same probe to finish.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_NRF53

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/flash_probe.nv"
DRIVER="$REPO/orbit/bsp/nordic/blocks/nrf53_nvmc.nv"
BLINK="$REPO/examples/intro/blink.nv"
SLUG=nrf5340-dk
CHIP=nRF5340_xxAA
LO=000f8000
HI=00100000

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
echo "  bsp-$SLUG — the block device on the chip's flash"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-readelf arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_flash_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/flash.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=$SLUG --cov --memory-report=none \
      -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 && [ -f "$ELF" ]; then
  pass "the probe builds for $SLUG"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if grep -qE "^block_region += \[0xF8000, 0x8000\]" "$PKG/novo.toml"; then
  pass "the manifest's block_region is 0xF8000 for 0x8000 bytes, the top 32 KB of the application core's flash"
else
  fail "the manifest's block_region is not 0xF8000 for 0x8000 bytes, the top 32 KB of the application core's flash" "$(grep -n block_region "$PKG/novo.toml")"
fi
sym() { arm-none-eabi-nm "$ELF" | awk -v n="$1" '$3 == n {print $1}'; }
lo=$(sym __bss_storage_start); hi=$(sym __bss_storage_end)
if [ "$lo" = "$LO" ] && [ "$hi" = "$HI" ]; then
  pass "the image reserves 0x$LO to 0x$HI as .bss_storage, the manifest's region"
else
  fail "the image's .bss_storage is ${lo:-undefined} to ${hi:-undefined}, not $LO to $HI"
fi
if grep -qE "\.bss_storage +NOBITS +$LO" <<< "$(arm-none-eabi-readelf -S "$ELF")"; then
  pass "the region is a section with no contents (NOBITS), so flashing does not write it"
else
  fail "the region's section is not NOBITS at 0x$LO" \
       "$(arm-none-eabi-readelf -S "$ELF" | grep storage)"
fi
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk -v f="$(basename "$DRIVER")" '$1 == f' | wc -l)
if grep -q "hal.block on Nrf53Nvmc (hal_block)" "$WORK/build.log" && [ "$rows" -gt 0 ]; then
  pass "the image's hal.block is Nrf53Nvmc ($rows line-table rows in $(basename "$DRIVER"))"
else
  fail "the image's hal.block is not Nrf53Nvmc" "rows=$rows; $(grep "board's drivers" "$WORK/build.log")"
fi

# ── 2. the bound ───────────────────────────────────────────────────────────
echo ""
echo "2. the image stays below the region"
# Each program header with bytes in the file is something probe-rs
# writes to flash; none may start or end inside the region.
over=$(arm-none-eabi-readelf -lW "$ELF" | awk -v lo=$((16#$LO)) -v hi=$((16#$HI)) '
  $1 == "LOAD" { pa = strtonum($4); fs = strtonum($5)
                 if (fs > 0 && pa < hi && pa + fs > lo) print $0 }')
if [ -z "$over" ]; then
  pass "no segment written to flash reaches 0x$LO to 0x$HI"
else
  fail "a segment written to flash reaches the region" "$over"
fi
ld="$WORK/_novo/flash_probe_$SLUG.ld"
if grep -qE 'FLASH \(rx\) : ORIGIN = 0x00000000, LENGTH = 992K' "$ld"; then
  pass "the linker script's FLASH region stops at 0x$LO, so an image that would reach the region does not link"
else
  fail "the linker script's FLASH region does not stop at 0x$LO" "$(grep -A4 MEMORY "$ld")"
fi

# ── 3. the bench ───────────────────────────────────────────────────────────
echo ""
echo "3. the device, on the board"
if [ -z "${NOVO_BENCH_NRF53:-}" ]; then
  skip "NOVO_BENCH_NRF53 is unset; set it to the board's probe (1366:1065:<serial>) to run sections 3 to 6"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_NRF53 is set and probe-rs is not installed"
  finish
fi
SEL="$NOVO_BENCH_NRF53"
wait_probe() {
  while grep -qF -- "$SEL" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
# pr <verb> <args>: probe-rs on the board's probe, run again when it
# fails to attach.
pr() {
  local verb="$1" try; shift
  for try in 1 2 3; do
    wait_probe
    timeout 60 probe-rs "$verb" --chip "$CHIP" --probe "$SEL" "$@" && return 0
    sleep 2
  done
  return 1
}
# prepare: what the board needs before probe-rs flashes the probe over
# the image it runs now.  Blink is flashed over the probe, which spins
# in its last loop, and needs nothing.
prepare() { :; }
# probe-rs cannot reset and halt the application core while some
# images run (the boards page's rows of 2026-10-06 and 2026-10-07), and
# J-Link Commander's connect, reset and halt recovers it, so each flash
# is preceded by one.
prepare() {
  command -v JLinkExe > /dev/null 2>&1 || return 0
  wait_probe
  printf 'r\nh\nq\n' > "$WORK/jlink.cmd"
  timeout 30 JLinkExe -SelectEmuBySN "${SEL##*:}" -device nRF5340_xxAA_APP -if SWD -speed 4000 \
    -autoconnect 1 -CommandFile "$WORK/jlink.cmd" > "$WORK/jlink.log" 2>&1 || true
}
# The probe runs with RTT until it says it is done, or 60 seconds pass.
prepare
wait_probe
timeout 60 probe-rs run --chip "$CHIP" --probe "$SEL" "$ELF" > "$WORK/run.log" 2>&1 &
runner=$!
for _ in $(seq 1 600); do
  grep -aq 'probe done' "$WORK/run.log" && break
  sleep 0.1
done
sleep 0.3
kill "$runner" 2> /dev/null
wait "$runner" 2> /dev/null
out=$(sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$WORK/run.log")
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' <<< "$out" | tail -24)"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9]*\\)$/\\1/p" <<< "$out" | head -1; }
expect "erase size=4096"         "the driver's erase size is 4096 bytes"
expect "write size=4"         "its write granularity is 4 bytes"
expect "region=$((16#$LO))"           "the board builds it on the region's start, 0x$LO"
expect "region bytes=$((16#$HI - 16#$LO))" "and length, $((16#$HI - 16#$LO)) bytes"
expect "count=8"              "hal.block.count() is 8, one block per erase unit of the region"
expect "size=512"                     "hal.block.size() is 512"
expect "read -1=-1"                   "a read of block -1 is refused"
expect "read count=-1"                "a read of the block one past the last is refused"
expect "write count=-1"               "and a write of it"
expect "erase count=-1"               "and an erase of it"
expect "erase first=0"                "the region's first erase unit erases"
expect "erased bytes=4096"       "and every one of its 4096 bytes then reads 0xFF"
expect "write first=0"                "a 256-byte pattern is written"
expect "first read back=256"          "and reads back"
expect "write second=0"               "a second write to the same words, clearing more bits, is taken"
expect "second read back=256"         "and reads back: the bits the first write cleared stayed clear"
expect "sets bits=3"                  "a write that would set bits is refused as FLASH_SETS_BITS"
expect "kept after refusal=256"       "and the flash holds what it held"
expect "misaligned erase=2"           "an erase not at an erase unit's start is refused as FLASH_MISALIGNED"
expect "misaligned write=2"           "so is a write not on a write unit"
expect "misaligned length=2"          "and a write whose length is not a whole number of write units"
expect "outside erase below=1"        "an erase below the region is refused as FLASH_OUTSIDE_REGION"
expect "outside erase above=1"        "and one above it"
expect "outside write below=1"        "a write below the region is refused as FLASH_OUTSIDE_REGION"
expect "outside write across=1"       "and one that runs past its end"
expect "kept after refusals=256"      "and no refusal changed a byte"
expect "erase again=0"                "the unit erases again"
expect "erased again=4096"       "and reads 0xFF in every byte"
expect "erase 0=0"                    "hal.block erases block 0"
expect "bytes reading 0xFF=512"       "which then reads 0xFF in all 512 bytes"
expect "write 0=0"                    "hal.block writes a pattern to block 0"
expect "bytes read back=512"          "and reads it back through a cleared buffer"
expect "irqs=0"                       "no interrupt was counted: each operation finishes before it returns"
expect "disarm=0"                     "so block_disarm finds nothing outstanding"
expect "short write=1"                "a block written from 6 bytes"
expect "short read back=512"          "reads those 6 and 0xFF in the other 506"
expect "misaligned count=0"           "a region that does not start on an erase unit holds no block"
expect "misaligned size=0"            "and its block size is 0"
expect "misaligned region erase=1"    "and every address of it is outside: an erase is refused as FLASH_OUTSIDE_REGION"
expect "beyond count=0"               "a region that runs past the end of the flash holds no block"
expect "final write=0"                "the pattern is written once more for the debug probe to read"
expect "probe done"                   "the probe runs to its end"
us=$(value "erase us"); wus=$(value "write us")
if [ -n "$us" ]; then
  pass "an erase of the unit took $us µs, a write of 256 bytes $wus µs, by the core's cycle counter"
fi

# ── 4. coverage ────────────────────────────────────────────────────────────
echo ""
echo "4. line coverage of the driver, on the board"
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if pr read b8 "$addr" "$((16#$size))" -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" \
             "$WORK/_novo/flash_probe_$SLUG" "$DRIVER"); then
    pass "every line of $(basename "$DRIVER") with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |')"
  else
    fail "lines of $(basename "$DRIVER") that did not run" "$cov"
  fi
else
  fail "the coverage table could not be read" "$(tail -3 "$WORK/read.log")"
fi

# ── 5. the bytes, through the debug probe ──────────────────────────────────
echo ""
echo "5. the bytes, read through the debug probe"
# check_bytes <file>: the region's first 256 bytes are the pattern, the
# 256 after them 0xFF.
check_bytes() {
  python3 - "$1" <<'EOF'
import sys
b = open(sys.argv[1], "rb").read()
want = bytes(((i * 7 + 3) & 0xFF) for i in range(256)) + b"\xff" * 256
sys.exit(0 if b == want else 1)
EOF
}
if pr read b8 "0x$LO" 512 -o "$WORK/bytes.bin" -f binary > "$WORK/bytes.log" 2>&1 \
   && check_bytes "$WORK/bytes.bin"; then
  pass "0x$LO holds the probe's 256-byte pattern, and the 256 bytes after it read 0xFF"
else
  fail "the region's bytes are not the probe's pattern" "$(od -A x -t x1 "$WORK/bytes.bin" 2>/dev/null | head -4; tail -2 "$WORK/bytes.log")"
fi

# ── 6. blink, last ─────────────────────────────────────────────────────────
echo ""
echo "6. blink, flashed last"
if (cd "$WORK" && "$NOVO" build --target=$SLUG --memory-report=none -o "$WORK/blink.elf" "$BLINK") \
     > "$WORK/blink.log" 2>&1 \
   && pr download "$WORK/blink.elf" > "$WORK/dl.log" 2>&1 \
   && pr reset > /dev/null 2>&1; then
  pass "blink builds and is flashed"
else
  fail "blink could not be built or flashed" "$(tail -4 "$WORK/blink.log" "$WORK/dl.log" 2>/dev/null)"
  finish
fi
sleep 1
if pr read b8 "0x$LO" 512 -o "$WORK/bytes2.bin" -f binary > /dev/null 2>&1 \
   && check_bytes "$WORK/bytes2.bin"; then
  pass "the region's bytes are as the probe left them, through a new image and a reset"
else
  fail "the region's bytes changed when blink was flashed" "$(od -A x -t x1 "$WORK/bytes2.bin" 2>/dev/null | head -4)"
fi
# The LED's pin, P0.28 (LED1) in P0.OUT (0x50842504), read through the probe a few times over two
# seconds: blink drives it high and low every 500 ms.
seen=""
for _ in 1 2 3 4 5 6 7 8; do
  v=$(pr read b32 0x50842504 1 2>/dev/null | awk '{print $2}' | tail -1)
  [ -n "$v" ] && seen="$seen $(( (16#$v >> 28) & 1 ))"
  sleep 0.25
done
if grep -q 0 <<< "$seen" && grep -q 1 <<< "$seen"; then
  pass "blink runs: the LED's pin read$seen"
else
  fail "the LED's pin did not toggle: it read${seen:- nothing}"
fi

finish
