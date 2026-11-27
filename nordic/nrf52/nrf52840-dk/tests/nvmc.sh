#!/bin/bash
# The nRF52840-DK's block device: `hal.block` on the chip's flash,
# through the Nordic NVMC driver in novo-lang
# (orbit/bsp/nordic/blocks/nrf_nvmc.nv), which the board names with
# `@hal(block)`.
#
#   bash tests/nvmc.sh                                   # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/nvmc.sh  # and the bench
#
# Without a board the suite checks the driver and the bound it depends
# on:
#
#   1. the probe builds with `--cov`, and its image reserves the top
#      32 KB of flash as `.bss_storage`, a section with no contents, so
#      flashing never writes it; the region the board names with
#      `@hal(block)` is that range; the image's hal.block is the
#      novo-lang driver, with no C block driver in it;
#   2. every part of the image that is written to flash ends below the
#      region, and the linker script's FLASH region stops where it starts,
#      so the linker refuses an image that would grow into the blocks.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes
# tests/nvmc_probe.nv, which reads, erases and writes blocks 6 and 7,
# and checks:
#
#   3. eight blocks of 512 bytes; a block outside them is refused; an
#      erased block reads 0xFF in every byte; a written block reads back;
#      no interrupt was counted; a region that does not start on a page,
#      or runs past the flash, holds no block; the driver's erase size
#      and write granularity, its erase and write on block 6's page, a
#      second write clearing more bits, and the refusals of a write that
#      sets bits, of a misaligned erase or write and of an address outside
#      the region, each by its name;
#   4. every line of nrf_nvmc.nv with a coverage hook ran, but for a line
#      a `cov: skip` marker excuses with its reason;
#   5. the counter the probe keeps in block 7 is one higher after a reset
#      of the board than before it: a write survives the reset.
#
# One probe-rs runs at a time on the DK's probe: the bench section waits
# for any other to finish.  It resets the board when it is done.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
CHIP_NV="$PKG/../chips/nrf52840/src/chip.nv"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/nvmc_probe.nv"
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
echo "  bsp-nrf52840-dk — the block device on the chip's flash"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-readelf arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_nvmc_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/nvmc.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk --cov --memory-report=none \
      -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 && [ -f "$ELF" ]; then
  pass "the probe builds for nrf52840-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
sym() { arm-none-eabi-nm "$ELF" | awk -v n="$1" '$3 == n {print $1}'; }
lo=$(sym __bss_storage_start); hi=$(sym __bss_storage_end)
if [ "$lo" = "000f8000" ] && [ "$hi" = "00100000" ]; then
  pass "the block region is 0xf8000 to 0x100000, the top 32 KB of flash"
else
  fail "the block region is ${lo:-undefined} to ${hi:-undefined}, not 000f8000 to 00100000"
fi
if grep -qE '\.bss_storage +NOBITS +000f8000' <<< "$(arm-none-eabi-readelf -S "$ELF")"; then
  pass "the region is a section with no contents (NOBITS), so flashing does not write it"
else
  fail "the region's section is not NOBITS at 0xf8000" \
       "$(arm-none-eabi-readelf -S "$ELF" | grep storage)"
fi
if grep -qE '^block_region += \[0xF8000, 0x8000\]' "$PKG/novo.toml" \
   && grep -qE '^ +NrfNvmc \{ nvmc: NrfNvmcRegs\.of\(NVMC\), base: bsp\.board\.block_region_start\(\),$' "$CHIP_NV"; then
  pass "the manifest's block_region is that region, 0xF8000 for 0x8000 bytes, and the board's @hal(block) driver is built on it"
else
  fail "the manifest's block_region is not 0xF8000 for 0x8000 bytes, or the board's @hal(block) driver is not built on it" \
       "$(grep -n block_region "$PKG/novo.toml" "$CHIP_NV")"
fi
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_nvmc.nv"' | wc -l)
if grep -q "hal.block on NrfNvmc (hal_block)" "$WORK/build.log" && [ "$rows" -gt 0 ] \
   && ! grep -qE ' _nvmc_(buf|page|wait_ready|erase_page)$' <<< "$(arm-none-eabi-nm "$ELF")"; then
  pass "the image's hal.block is the NVMC driver in novo-lang ($rows line-table rows in nrf_nvmc.nv), with no C block driver"
else
  fail "the image's hal.block is not the novo-lang driver" \
       "rows=$rows; $(grep "board's drivers" "$WORK/build.log")"
fi

# ── 2. the bound ───────────────────────────────────────────────────────────
echo ""
echo "2. the image stays below the blocks"
# Each program header with bytes in the file is something probe-rs
# writes to flash; its load address plus its size must not pass the
# region's start.
over=$(arm-none-eabi-readelf -lW "$ELF" | awk -v lo=$((16#$lo)) '
  $1 == "LOAD" { pa = strtonum($4); fs = strtonum($5)
                 if (fs > 0 && pa < lo && pa + fs > lo) print $0
                 if (fs > 0 && pa >= lo && pa < lo + 32768) print $0 }')
if [ -z "$over" ]; then
  pass "every segment written to flash ends below 0xf8000"
else
  fail "a segment written to flash reaches the blocks" "$over"
fi
ld="$WORK/_novo/nvmc_probe_nrf52840-dk.ld"
if grep -qE 'FLASH \(rx\) : ORIGIN = 0x00000000, LENGTH = 992K' "$ld"; then
  pass "the linker script's FLASH region is 992 KB, so an image that would reach the blocks does not link"
else
  fail "the linker script's FLASH region is not 992 KB" "$(grep -A4 MEMORY "$ld")"
fi

# ── 3. the bench ───────────────────────────────────────────────────────────
echo ""
echo "3. the device, on the DK"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1015:<serial>) to run sections 3 to 5"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi

# rtt <log> <verb...>: runs probe-rs with RTT until the probe says it is
# done, or 25 seconds pass.
rtt() {
  local log="$1"; shift
  while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
  timeout 25 probe-rs "$@" --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" > "$log" 2>&1 &
  local runner=$!
  for _ in $(seq 1 250); do
    grep -aq 'probe done' "$log" && break
    sleep 0.1
  done
  kill "$runner" 2> /dev/null
  wait "$runner" 2> /dev/null
  sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$log"
}
# The probe writes blocks 6 and 7, which a volume on the device, such as
# sensorhub's, also uses.  Their two pages are saved before the first run
# and written back after the last reset, so the volume keeps its records.
PAGES_ADDR=0xfe000
probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" --output "$WORK/pages.bin" --format binary b8 "$PAGES_ADDR" 8192 \
  > "$WORK/save.log" 2>&1 || true
if [ "$(stat -c %s "$WORK/pages.bin" 2>/dev/null || echo 0)" = 8192 ]; then
  pass "the two blocks the probe writes are saved before the run"
else
  fail "the two blocks the probe writes could not be saved" "$(tail -3 "$WORK/save.log")"
fi
out=$(rtt "$WORK/run1.log" run)
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' <<< "$out" | tail -24)"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9a-z]*\\)$/\\1/p" <<< "$out" | head -1; }
expect "count=8"                 "hal.block.count() is 8"
expect "size=512"                "hal.block.size() is 512"
expect "read -1=-1"              "a read of block -1 is refused"
expect "read count=-1"           "a read of block 8, one past the last, is refused"
expect "write count=-1"          "and a write of it"
expect "erase count=-1"          "and an erase of it"
expect "erase 6=0"               "block 6 erases"
expect "bytes reading 0xFF=512"  "and every byte of it then reads 0xFF"
expect "write 6=0"               "a pattern is written to block 6"
expect "bytes read back=512"     "and read back through a cleared buffer, all 512 bytes"
expect "irqs=0"                  "no interrupt was counted: the NVMC has none, and each arm finishes before it returns"
expect "disarm=0"                "so block_disarm finds nothing outstanding"
expect "misaligned count=0"      "a region that does not start on a page holds no block"
expect "misaligned size=0"       "and its block size is 0"
expect "beyond count=0"          "a region that runs past the end of the flash holds no block"
expect "erase size=4096"         "the driver's erase size is a 4096-byte page"
expect "at_region erase size=4096" "at_region rebuilds the driver on another region, one page"
expect "at_region outside=1"       "which refuses block 6's page with FLASH_OUTSIDE_REGION"
expect "write size=4"            "its write granularity is a 32-bit word"
expect "erase page 6=0"          "its erase of block 6's page answers FLASH_OK"
expect "write page 6=0"          "a write to the page answers FLASH_OK"
expect "write page 6 again=0"    "and a second write to the same words, clearing more bits"
expect "sets bits=3"             "a write that would set bits is refused as FLASH_SETS_BITS"
expect "misaligned erase=2"      "an erase not at a page's start is refused as FLASH_MISALIGNED"
expect "misaligned write=2"      "so is a write not on a word"
expect "misaligned length=2"     "and a write whose length is not a whole number of words"
expect "outside erase=1"         "an erase below the region is refused as FLASH_OUTSIDE_REGION"
expect "outside write=1"         "and a write that runs past its end"
expect "misaligned region erase=1" "every address of a region the flash does not hold is outside"
expect "short write=1"           "a block written from 6 bytes is taken"
expect "probe done"              "the probe runs to its end"
erase=$(value "erase cycles"); write=$(value "write cycles")
if [ -n "$erase" ]; then
  pass "an erase held the core for $((erase / 64000)) ms, a write (erase and program) for $((write / 64000)) ms, at 64 MHz"
fi
before=$(value "counter found")

# ── 4. coverage ────────────────────────────────────────────────────────────
echo ""
echo "4. line coverage of the NVMC driver, on the board"
# The table's address and size, from the image's symbol table; the core
# runs the probe's last loop, so the table is the first run's.
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" \
             "$WORK/_novo/nvmc_probe_nrf52840-dk" "$(cd "$PKG/../../blocks" && pwd)/nrf_nvmc.nv"); then
    pass "every line of nrf_nvmc.nv with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |')"
  else
    fail "lines of nrf_nvmc.nv that did not run" "$cov"
  fi
else
  fail "the coverage table could not be read" "$(tail -3 "$WORK/read.log")"
fi

# ── 5. across a reset ──────────────────────────────────────────────────────
echo ""
echo "5. a write survives a reset"
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1
out=$(rtt "$WORK/run2.log" attach)
after=$(value "counter found")
if [ "$before" = "none" ]; then before=0; fi
if [ -n "$after" ] && [ "$after" != "none" ] && [ "$after" = "$((before + 1))" ]; then
  pass "the counter in block 7 read $before before the reset and $after after it"
else
  fail "the counter read ${before:-nothing} before the reset and ${after:-nothing} after it" \
       "$(grep -av '^\s*$' "$WORK/run2.log" | tail -12)"
fi
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

# ── 6. the volume's blocks are put back ──────────────────────────────
echo ""
echo "6. the two blocks the probe wrote are restored"
if [ "$(stat -c %s "$WORK/pages.bin" 2>/dev/null || echo 0)" = 8192 ] \
   && probe-rs download --chip "$CHIP" --probe "$NOVO_BENCH_DK" --binary-format bin \
        --base-address "$PAGES_ADDR" "$WORK/pages.bin" > "$WORK/restore.log" 2>&1 \
   && probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" --output "$WORK/pages2.bin" --format binary b8 "$PAGES_ADDR" 8192 \
        > /dev/null 2>&1 \
   && cmp -s "$WORK/pages.bin" "$WORK/pages2.bin"; then
  pass "blocks 6 and 7 read back as they were before the run"
else
  fail "blocks 6 and 7 were not restored" "$(tail -4 "$WORK/restore.log" 2>/dev/null)"
fi
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

finish
