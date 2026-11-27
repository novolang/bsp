#!/bin/bash
# orbit/bsp/nordic/nrf54/nrf54l15-dk/tests/run.sh — the nRF54L15 DK: the
# board's probes and the radio probes built, and the package checked
# against a fresh import.
#
# NOT RUN ON A CHIP.  No nRF54L15 board has been attached, so the suite has
# no bench section: it checks that the programs a bring-up starts with
# build for the board, that the image keeps SystemInit and the RTT block,
# that the console's handler lands in the slot of the board's line, and that
# the package matches its SVD.  planning/NRF54L15-BRING-UP.md is the sheet
# for the day a board arrives.
#
# The radio probes (radio_tx, radio_rx) are the nRF54LM20 DK's: they name
# the RADIO, TIMER10, the DPPI controllers, the PPI bridges, the GRTC and the
# CLOCK at addresses that are equal on the two chips (planning/
# NRF54L15-BRING-UP.md, section 2), so one source builds for both.
#
# Needs the arm-none-eabi binutils.  The compiler is $NOVO, or bin/novo in
# the repository this package sits in.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
RADIO_PROBES="$PKG/../nrf54lm20-dk/tests"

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
echo "  bsp-nrf54l15-dk — the probes, built (not run on a chip)"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_nrf54l15_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

section_addr() { arm-none-eabi-objdump -h "$1" | awk -v s="$2" '$2 == s {print "0x" $4}'; }
section_size() { arm-none-eabi-objdump -h "$1" | awk -v s="$2" '$2 == s {print "0x" $3}'; }
vector_word() {
  local base; base=$(section_addr "$1" .isr_vector)
  arm-none-eabi-objdump -s -j .isr_vector --start-address=$((base + 4 * $2)) \
      --stop-address=$((base + 4 * $2 + 4)) "$1" \
    | awk '/^ [0-9a-f]+ / {w=$2; print "0x" substr(w,7,2) substr(w,5,2) substr(w,3,2) substr(w,1,2); exit}'
}
sym() { arm-none-eabi-nm "$1" | awk -v n="$2" '$3 == n {print "0x" $1; exit}'; }

# ── 1. the builds ──────────────────────────────────────────────────────────
echo ""
echo "1. the builds"
build() {
  # build <name> <source> [flags]: the image is $WORK/<name>.elf
  local name="$1" src="$2"; shift 2
  (cd "$WORK" && "$NOVO" build --target=nrf54l15-dk --memory-report=none "$@" \
     -o "$WORK/$name.elf" "$src") > "$WORK/$name.log" 2>&1 && [ -f "$WORK/$name.elf" ]
}
for probe in "$HERE/board_hal_probe.nv" "$HERE/uart_echo.nv" "$RADIO_PROBES/radio_tx.nv" "$RADIO_PROBES/radio_rx.nv"; do
  name="$(basename "$probe" .nv)"
  flags=""
  [ "$name" = uart_echo ] && flags="--hci-uart=physical"
  if build "$name" "$probe" $flags; then
    pass "$name builds for nrf54l15-dk"
  else
    fail "$name does not build" "$(grep -E 'error' "$WORK/$name.log" | head -4)"
  fi
done
if build blink "$REPO/examples/intro/blink.nv"; then
  pass "examples/intro/blink.nv builds"
else
  fail "examples/intro/blink.nv does not build" "$(tail -4 "$WORK/blink.log")"
fi
if build blink_via_traits "$REPO/examples/hal/blink_via_traits.nv"; then
  pass "examples/hal/blink_via_traits.nv builds"
else
  fail "examples/hal/blink_via_traits.nv does not build" "$(tail -4 "$WORK/blink_via_traits.log")"
fi
# The Controller's HCI over UART image, with the radio blocks of the family: the
# nRF54 radio, the CCM and ECB, the random number generator and the P-256 engine
# at this chip's addresses.
if (cd "$REPO/orbit/ble" && "$NOVO" build --target=nrf54l15-dk --hci-uart=physical --memory-report=none \
      -o "$WORK/hci_nrf54.elf" rig/hci_uart_main.nv) > "$WORK/hci_nrf54.log" 2>&1 && [ -f "$WORK/hci_nrf54.elf" ]; then
  pass "orbit/ble/rig/hci_uart_main.nv builds for nrf54l15-dk"
else
  fail "orbit/ble/rig/hci_uart_main.nv does not build" "$(grep -E 'error' "$WORK/hci_nrf54.log" | head -4)"
fi
# The unit tests of the generator, which run on the host against the module of
# the family's blocks directory (the nRF54L15's facts).
if out=$(cd "$PKG/../blocks" && "$NOVO" test rng_nrf54.nv 2>&1) && grep -q ", 0 failed" <<< "$out"; then
  pass "the random number generator's unit tests pass: $(grep -E '[0-9]+ passed' <<< "$out" | sed 's/^ *//')"
else
  fail "the random number generator's unit tests" "$(tail -4 <<< "$out")"
fi
syms=$(arm-none-eabi-nm "$WORK/board_hal_probe.elf" 2>/dev/null)
if grep -q ' T SystemInit$' <<< "$syms" && grep -q ' _SEGGER_RTT$' <<< "$syms"; then
  pass "the probe's image carries SystemInit and the RTT block"
else
  fail "the probe's image lacks SystemInit or the RTT block"
fi

# ── 2. the image's layout ──────────────────────────────────────────────────
echo ""
echo "2. the image's layout"
elf="$WORK/uart_echo.elf"
if [ -f "$elf" ]; then
  # 16 core slots and the lines up to the declaration's last (GPIOTE30_1, 269).
  if [ "$(section_addr "$elf" .isr_vector)" = 0x00000000 ] \
     && [ $(( $(section_size "$elf" .isr_vector) )) -eq $(( (16 + 270) * 4 )) ]; then
    pass "the vector table is at 0 with 16 + 270 slots"
  else
    fail "the vector table's place or size" "$(arm-none-eabi-objdump -h "$elf" | grep isr_vector)"
  fi
  want=$(( $(sym "$elf" SERIAL20_IRQHandler) | 1 ))
  have=$(vector_word "$elf" $((16 + 198)))
  if [ -n "$have" ] && [ $((have)) -eq $want ]; then
    pass "SERIAL20_IRQHandler, line 198, is in slot 214"
  else
    fail "SERIAL20_IRQHandler is not in slot 214" "slot has $have, symbol is $want"
  fi
  want=$(( $(sym "$elf" GRTC_2_IRQHandler) | 1 ))
  have=$(vector_word "$elf" $((16 + 228)))
  if [ -n "$have" ] && [ $((have)) -eq $want ]; then
    pass "GRTC_2, line 228, is in slot 244"
  else
    fail "GRTC_2 is not in slot 244" "slot has $have, symbol is $want"
  fi
  if [ "$(sym "$elf" __bss_storage_start)" = 0x00175000 ]; then
    pass "the reserved data region starts at 0x175000"
  else
    fail "the reserved data region's start" "$(sym "$elf" __bss_storage_start)"
  fi
else
  fail "no uart_echo image to check"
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

finish
