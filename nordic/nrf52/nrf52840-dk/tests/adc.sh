#!/bin/bash
# hal.adc on the nRF52840-DK, through the nRF52 family's SAADC driver.
#
#   bash tests/adc.sh                                   # the build only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/adc.sh  # and the bench
#
# The program is examples/hal/adc_supply.nv, which reads input 8, the
# chip's supply (VDD), three times and logs each reading over RTT.  The
# driver is orbit/bsp/nordic/blocks/nrf_saadc.nv, which the board's
# src/bsp.nv uses through the family's hooks.  Without a board the
# script checks:
#
#   1. the program builds for the DK; the image's hal.adc is the
#      driver's, its line-table rows in nrf_saadc.nv, and the image
#      holds no C of a vendor's driver; a program that does not read the
#      ADC holds none of the driver.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes the image with
# probe-rs, which streams RTT, and checks:
#
#   2. three readings arrive, and the program reaches its last line;
#   3. each reading is the supply of a DK on USB or a coin cell: between
#      1700 and 3600 mV, the range the chip runs in;
#   4. each read_mv agrees with its read through the conversion
#      (3600 mV over 4096 steps), to within 30 mV: they are two
#      conversions of one supply.
#
# One probe-rs runs at a time on the DK's probe: the bench section waits
# for any other to finish, and resets the board when it is done.  The
# compiler is $NOVO, or bin/novo in the repository this package sits in.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROGRAM="$REPO/examples/hal/adc_supply.nv"
BLINK="$REPO/examples/hal/blink_via_traits.nv"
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
echo "  bsp-nrf52840-dk — hal.adc through the SAADC driver"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_adc_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/adc_supply.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
out=$(cd "$WORK" && "$NOVO" build --target=nrf52840-dk "$PROGRAM" 2>&1); rc=$?
if [ $rc -ne 0 ] || [ ! -f "$ELF" ]; then
  fail "adc_supply.nv does not build for the DK (rc=$rc)" "$(tail -8 <<< "$out")"
  finish
fi
syms=$(arm-none-eabi-nm "$ELF")
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_saadc.nv"' | wc -l)
if grep -q "NrfAdc_read_raw$" <<< "$syms" && [ "$rows" -gt 0 ]; then
  pass "the image's hal.adc is the SAADC driver ($rows line-table rows in nrf_saadc.nv)"
else
  fail "the image's hal.adc is not the driver's" "rows=$rows; $(grep -i 'adc' <<< "$syms")"
fi
if ! grep -qE "_saadc_(init|mode_trigger|offset_calibrate)$" <<< "$syms"; then
  pass "the image holds no C of a vendor's SAADC driver"
else
  fail "the image holds a vendor's SAADC driver" "$(grep -E '_saadc_(init|mode_trigger|offset_calibrate)$' <<< "$syms")"
fi
out=$(cd "$WORK" && "$NOVO" build --target=nrf52840-dk "$BLINK" 2>&1); rc=$?
blink_syms="$(arm-none-eabi-nm "$WORK/blink_via_traits.elf" 2>/dev/null)"
if [ $rc -eq 0 ] && ! grep -q "novo_hal_adc_read" <<< "$blink_syms" \
   && ! grep -q "NrfAdc" <<< "$blink_syms" \
   && [ "$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/blink_via_traits.elf" 2>/dev/null | awk '$1 == "nrf_saadc.nv"' | wc -l)" = 0 ]; then
  pass "a DK program that does not read the ADC holds none of the driver"
else
  fail "blink_via_traits on the DK carries the ADC driver (rc=$rc)" \
    "$(arm-none-eabi-nm "$WORK/blink_via_traits.elf" 2>&1 | grep -i 'adc')"
fi

# ── 2-4. the bench ─────────────────────────────────────────────────────────
echo ""
echo "2. the bench"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1015:<serial>)"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi

while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
timeout 30 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" \
  > "$WORK/rtt.log" 2>&1 &
runner=$!
for _ in $(seq 1 250); do
  grep -aq 'adc done' "$WORK/rtt.log" && break
  sleep 0.1
done
kill "$runner" 2> /dev/null
wait "$runner" 2> /dev/null
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

# RTT as probe-rs prints it: `[Terminal] ` where each read of the
# channel starts, and the host's time at the start of each line.
out=$(sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$WORK/rtt.log")
readings=$(grep -aE '^vdd [0-9]: raw=[0-9]+ mv=[0-9]+$' <<< "$out")
echo "$readings" | sed 's/^/    /'
if [ "$(grep -c . <<< "$readings")" = "3" ] && grep -qx "adc done" <<< "$out"; then
  pass "three readings arrive over RTT and the program reaches its last line"
else
  fail "the readings did not arrive" "$(tail -12 "$WORK/rtt.log")"
  finish
fi
in_range=1; agree=1
while read -r _ _ raw mv; do
  r=${raw#raw=}; m=${mv#mv=}
  [ "$m" -ge 1700 ] && [ "$m" -le 3600 ] || in_range=0
  d=$(( r * 3600 / 4096 - m )); [ "$d" -lt 0 ] && d=$(( -d ))
  [ "$d" -le 30 ] || agree=0
done <<< "$readings"
if [ "$in_range" = 1 ]; then
  pass "each reading of VDD is between 1700 and 3600 mV"
else
  fail "a reading of VDD is outside 1700 to 3600 mV"
fi
if [ "$agree" = 1 ]; then
  pass "each read_mv agrees with its read to within 30 mV"
else
  fail "a read_mv disagrees with its read by more than 30 mV"
fi
finish
