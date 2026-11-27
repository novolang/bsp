#!/bin/bash
# The nRF52840-DK's external flash: `hal.block` on the MX25R6435F beside the
# chip, through the QSPI driver in novo-lang
# (orbit/bsp/nordic/blocks/nrf_qspi_nor.nv), which the board names for the
# data region with `@hal(block_external)`.
#
#   bash tests/qspi.sh                                    # builds and the host rules
#   NOVO_BENCH_DK=1366:<pid>:<serial> bash tests/qspi.sh  # and the bench
#
# The probe is a project of its own, tests/external_data/, whose [flash] table
# puts the data region on the part: 256 KB at 4 MB into it, in place of the top
# 32 KB of the chip's flash, which the table's two slots take.  Without a board
# the suite checks:
#
#   1. the rules of nor_mx25r.nv over a simulated part (tests/qspi_host.sh);
#   2. the probe builds with `--cov`; the image's hal.block is the QSPI driver
#      and its hal.boot the NVMC's, the board's driver for the chip's own flash;
#      the image reserves no storage section at 0xF8000, which the chip's flash
#      does not hold any more; the program's flash stays below its slot.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes the probe, which reads,
# erases and writes the last blocks of the region, and checks:
#
#   3. the part answers C2 28 17; a block device of 64 blocks of 512 bytes on 4 KB
#      sectors written in words; a block outside it is refused; an erased block
#      reads 0xFF in every byte; a written block reads back; a write across the
#      boundary of two sectors and across a page boundary; the refusals of a
#      write that sets bits, of a misaligned erase, write and read, and of an
#      address outside the region, each by its name; the times of an erase, a
#      write and a read; a part that is not there leaves the peripheral
#      disabled and every operation failed, and the board's own instance starts
#      it again;
#   4. every line of nrf_qspi_nor.nv with a coverage hook ran, but for a line a
#      `cov: skip` marker excuses with its reason;
#   5. the counter the probe keeps in block 61 is one higher after a reset of the
#      board than before it: a write survives the reset.
#
# One probe-rs runs at a time on the DK's probe: the bench section waits for any
# other to finish.  It resets the board when it is done.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROJECT="$HERE/external_data"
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
echo "  bsp-nrf52840-dk — the block device on the external flash"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }

# ── 1. the rules ───────────────────────────────────────────────────────────
echo ""
echo "1. the rules of the part, on the host"
rules=$(NOVO="$NOVO" bash "$HERE/qspi_host.sh" 2>&1); rc=$?
if [ "$rc" = 0 ]; then
  pass "$(sed -n 's/^ *✓ \(all .* ran\): .*/\1/p' <<< "$rules" | head -1), and the tests pass"
else
  fail "the host suite of the rules" "$(tail -12 <<< "$rules")"
fi

for tool in arm-none-eabi-nm arm-none-eabi-readelf arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_qspi_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/qspi.elf"

# ── 2. the build ───────────────────────────────────────────────────────────
echo ""
echo "2. the build"
# The project is built from a copy, so that the build's files stay out of the package.
cp -r "$PROJECT" "$WORK/project"
if (cd "$WORK/project" && "$NOVO" build --target=nrf52840-dk --cov --memory-report=none \
      -o "$ELF" src/main.nv) > "$WORK/build.log" 2>&1 && [ -f "$ELF" ]; then
  pass "the probe project builds for nrf52840-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if grep -qF "hal.boot on NrfNvmc (hal_block), hal.block on NrfQspiNor (hal_block_external)" "$WORK/build.log"; then
  pass "hal.block is the QSPI driver the board names with @hal(block_external), and hal.boot the NVMC's"
else
  fail "the image's drivers are not the QSPI driver for hal.block" "$(grep "board's drivers" "$WORK/build.log")"
fi
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_qspi_nor.nv" || $1 == "nor_mx25r.nv"' | wc -l)
if [ "$rows" -gt 0 ]; then
  pass "the image's line table has $rows rows in nrf_qspi_nor.nv and nor_mx25r.nv"
else
  fail "the image's line table names neither the driver nor the rules"
fi
if grep -qE '\.bss_storage ' <<< "$(arm-none-eabi-readelf -SW "$ELF")"; then
  # The board's memory map still reserves its STORAGE region as a section with no contents; it is not written.
  if grep -qE '\.bss_storage +NOBITS' <<< "$(arm-none-eabi-readelf -SW "$ELF")"; then
    pass "the chip's old data region is a section with no contents (NOBITS), so flashing does not write it"
  else
    fail "the old data region's section has contents" "$(arm-none-eabi-readelf -SW "$ELF" | grep storage)"
  fi
else
  pass "the image has no storage section"
fi

# ── 3. the bench ───────────────────────────────────────────────────────────
echo ""
echo "3. the device, on the DK"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:<pid>:<serial>) to run sections 3 to 5"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi

# rtt <log> <verb...>: runs probe-rs with RTT until the probe says it is
# done, or 60 seconds pass (the erases of a sector take some tens of ms).
rtt() {
  local log="$1"; shift
  while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
  timeout 60 probe-rs "$@" --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" > "$log" 2>&1 &
  local runner=$!
  for _ in $(seq 1 600); do
    grep -aq 'probe done' "$log" && break
    sleep 0.1
  done
  kill "$runner" 2> /dev/null
  wait "$runner" 2> /dev/null
  sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$log"
}
out=$(rtt "$WORK/run1.log" run)
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' <<< "$out" | tail -24)"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9a-z]*\\)$/\\1/p" <<< "$out" | head -1; }
expect "region start=4194304"     "hal.block's region starts 4 MB into the part, where the table puts it"
expect "region bytes=262144"      "and is 256 KB"
expect "erase size=4096"          "the erase unit is the part's 4 KB sector"
expect "write size=4"             "the write unit is a word"
expect "count=64"                 "hal.block.count() is 64"
expect "size=512"                 "hal.block.size() is 512"
expect "read -1=-1"               "a read of block -1 is refused"
expect "read count=-1"            "a read of block 64, one past the last, is refused"
expect "write count=-1"           "and a write of it"
expect "erase count=-1"           "and an erase of it"
expect "read 61=0"                "block 61 reads"
expect "write 61=0"               "and takes the counter"
expect "erase 62=0"               "block 62 erases"
expect "bytes reading 0xFF=512"   "and every byte of it then reads 0xFF"
expect "write 62=0"               "a pattern is written to block 62"
expect "bytes read back=512"      "and read back through a cleared buffer, all 512 bytes"
expect "irqs=0"                   "no interrupt was counted: the driver is polled, and each arm finishes before it returns"
expect "disarm=0"                 "so block_disarm finds nothing outstanding"
expect "erase_at 63=0"            "the region surface erases the sector at offset 63 × 4096"
expect "erase_at misaligned=2"    "an erase not at a sector's start is refused as FLASH_MISALIGNED"
expect "erase_at outside=1"       "one at the region's end as FLASH_OUTSIDE_REGION"
expect "read_at past a block=1"   "a read of more than the 512 bytes of the buffer is refused before the driver is called"
expect "read_at 63=0"             "read_at answers FLASH_OK"
expect "read_at 63 erased=510"    "and the first and the last of its 16 bytes read 0xFF"
expect "write_at 63=0"            "write_at programs four bytes"
expect "read_at 63 written=0"     "and read_at reads them"
expect "written bytes=$((0x5A + 0xA5 + 0x3C + 0xC3))" "and they are the four written"
expect "id=12724247"              "the part answers C2 28 17, the MX25R6435F"
expect "driver erase size=4096"   "the driver's erase size is a 4096-byte sector"
expect "driver write size=4"      "its write granularity is a 32-bit word"
expect "erase sector 62=0"        "its erase of block 62's sector answers FLASH_OK"
expect "write sector 62=0"        "a write to the sector answers FLASH_OK"
expect "write sector 62 again=0"  "and a second write to the same bytes, clearing more bits"
expect "sets bits=3"              "a write that would set bits is refused as FLASH_SETS_BITS"
expect "misaligned erase=2"       "an erase not at a sector's start is refused as FLASH_MISALIGNED"
expect "misaligned write=2"       "so is a write not on a word"
expect "misaligned length=2"      "and a write whose length is not a whole number of words"
expect "outside erase=1"          "an erase below the region is refused as FLASH_OUTSIDE_REGION"
expect "outside write=1"          "and a write that runs past its end"
expect "short write=0"            "a block written from 9 bytes is refused, not a whole number of words"
expect "at_region erase size=4096" "at_region rebuilds the driver on another region of the part, with the same 4 KB sector"
expect "at_region count=1"        "a region of one sector holds one block, a block to a sector"
expect "at_region erase=0"        "the sector in it erases"
expect "at_region outside=1"      "and the next sector, outside it, is refused as FLASH_OUTSIDE_REGION"
expect "erase sector 62 again=0"  "sector 62 erases again"
expect "erase sector 63=0"        "and sector 63"
expect "write across=0"           "16 bytes written across the boundary of the two sectors, and of two pages, are taken"
expect "read across=0"            "and read"
expect "across bytes=16"          "all 16 bytes of them as written"
expect "erase sector 63 after=0"  "sector 63 erases"
expect "tail bytes kept=8"        "the 8 bytes before the boundary, in sector 62, are as written"
expect "head bytes erased=8"      "and the 8 after it, in sector 63, read 0xFF"
expect "write over a page=0"      "16 bytes written from 8 bytes before the end of a page are taken"
expect "page bytes=16"            "and read back as written"
expect "write 512=0"              "a block of 512 bytes, two pages, is written"
expect "read 512=0"               "and read"
expect "block bytes=512"          "all 512 bytes as written"
expect "read misaligned=2"        "a read not on a word is refused as FLASH_MISALIGNED"
expect "read length=2"            "so is a read whose length is not a whole number of words"
expect "read too long=1"          "a read of more than a block is refused as FLASH_OUTSIDE_REGION"
expect "read outside=1"           "and a read below the region"
expect "misaligned count=0"       "a region that does not start on a sector holds no block"
expect "misaligned size=0"        "and its block size is 0"
expect "misaligned region erase=1" "every address of a region the part does not hold is outside"
expect "beyond count=0"           "a region that runs past the end of the part holds no block"
expect "absent id differs=1"      "a part that is not there reads another identity"
expect "absent enabled=0"         "and the driver leaves the peripheral disabled"
expect "absent erase=5"           "an erase on it answers FLASH_FAILED"
expect "absent write=5"           "a write on it answers FLASH_FAILED"
expect "absent read=5"            "and a read"
expect "id again=12724247"        "the board's own instance starts the peripheral again and reads C2 28 17"
expect "enabled again=1"          "the peripheral is enabled"
expect "block after=512"          "and block 62 reads back as it was written"
expect "erase sector 63 last=0"   "the probe leaves its sectors erased"
expect "probe done"               "the probe runs to its end"
erase=$(value "erase cycles"); write=$(value "write cycles"); read=$(value "read cycles")
w512=$(value "write 512 cycles"); r512=$(value "read 512 cycles")
if [ -n "$erase" ] && [ -n "$write" ] && [ -n "$read" ]; then
  pass "an erase held the core for $((erase / 64000)) ms, a block's write (erase and program) for $((write / 64000)) ms, a block's read for $((read / 64)) us, at 64 MHz"
fi
if [ -n "$w512" ] && [ -n "$r512" ]; then
  pass "512 bytes programmed in $((w512 / 64)) us ($((512 * 64000000 / w512 / 1000)) kB/s) and read in $((r512 / 64)) us ($((512 * 64000000 / r512 / 1000)) kB/s)"
fi
before=$(value "counter found")

# ── 4. coverage ────────────────────────────────────────────────────────────
echo ""
echo "4. line coverage of the QSPI driver, on the board"
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" \
             "$WORK/_novo/main_nrf52840-dk" "$(cd "$PKG/../../blocks" && pwd)/nrf_qspi_nor.nv"); then
    pass "every line of nrf_qspi_nor.nv with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |')"
  else
    fail "lines of nrf_qspi_nor.nv that did not run" "$cov"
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
  pass "the counter in block 61 read $before before the reset and $after after it"
else
  fail "the counter read ${before:-nothing} before the reset and ${after:-nothing} after it" \
       "$(grep -av '^\s*$' "$WORK/run2.log" | tail -12)"
fi
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

finish
