#!/bin/bash
# The BBC micro:bit's watchdog under QEMU: the build only.  The board
# names the nRF51822's WDT with `@hal(watchdog)`, through
# orbit/bsp/nordic/blocks/nrf_wdt.nv, and the probe builds against it.
# QEMU's micro:bit models no WDT, so nothing on the machine resets it.
# The driver is the nRF52's and nRF53's too, which the PCA10001's, the
# nRF52840-DK's and the nRF5340-DK's suites run on the bench.
#
#   bash tests/watchdog.sh

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-microbit — the watchdog through hal.watchdog, built"
echo "══════════════════════════════════════════"
[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_watchdog_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
if (cd "$WORK" && "$NOVO" build --target=microbit --cov --memory-report=none \
      -o "$WORK/watchdog.elf" "$REPO/tests/embedded/watchdog_probe.nv") > "$WORK/build.log" 2>&1 \
   && [ -f "$WORK/watchdog.elf" ]; then
  pass "the probe builds for microbit"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
fi
if grep -q "hal.watchdog on NrfWdt (hal_watchdog)" "$WORK/build.log"; then
  pass "the image's hal.watchdog is NrfWdt"
else
  fail "the image's hal.watchdog is not NrfWdt" "$(grep "board's drivers" "$WORK/build.log")"
fi
echo "══════════════════════════════════════════"
echo "  pass=$PASS fail=$FAIL"
echo "══════════════════════════════════════════"
[ "$FAIL" = "0" ]
