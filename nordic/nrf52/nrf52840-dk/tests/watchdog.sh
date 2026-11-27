#!/bin/bash
# The nRF52840-DK's watchdog: the WDT, through its driver,
# orbit/bsp/nordic/blocks/nrf_wdt.nv, which the board names with
# `@hal(watchdog)`, and the reset reason the nRF52 family runtime reads
# from RESETREAS.
#
#   bash tests/watchdog.sh                                       # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/watchdog.sh      # and the bench
#
# The checks are tests/embedded/watchdog_bench.sh's.  On this chip the
# WDT counts the 32.768 kHz low-frequency clock, from its RC oscillator
# (±4.5 % uncalibrated) unless a program starts the crystal; it cannot be stopped, and
# its timeout cannot change while it runs, and a soft reset leaves it
# running.  The suite resets the chip through its pin.  The
# board's last image is sensorhub's, through
# orbit/sensorhub/tests/bench.sh, which also needs gdb-multiarch, QEMU
# and `script`.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SLUG=nrf52840-dk
CHIP=nRF52840_xxAA
BENCH_VAR=NOVO_BENCH_DK
DRIVER="$(cd "$HERE/../../../blocks" && pwd)/nrf_wdt.nv"
DRIVER_TYPE=NrfWdt
FIRST_REASON=2
WATCHDOG_REASON=3
TIMEOUT_READ=1000
TOL_PCT=5
CAN_STOP=0
START_SAME=1
START_OTHER=0
LED_ADDR=0x50000504
LED_BIT=13

WDT_RUN_ADDR=0x40010400
WDT_RUN_BIT=0

# A soft reset, which is the debugger's reset here, leaves the WDT
# running; a pin reset stops it.  probe-rs pulls the reset pin when it
# connects under reset, and then reports that it could not attach, so
# the answer is not read: the suite reads RUNSTATUS after it.
HARD_RESET() {
  wait_probe
  timeout 30 probe-rs reset --chip "$CHIP" --probe "$SEL" --connect-under-reset > /dev/null 2>&1 || true
}

# Blink first, through the pin reset, so no watchdog runs when
# sensorhub's bench flashes over it with a soft reset; then sensorhub.
board_last() {
  flash_blink
  echo ""
  echo "5. sensorhub, flashed last"
  local sh="$REPO/orbit/sensorhub/tests/bench.sh"
  if bash "$sh" > "$WORK/sensorhub.log" 2>&1; then
    pass "sensorhub's bench passes and leaves it running ($(grep 'pass=' "$WORK/sensorhub.log" | tr -s ' '))"
  else
    fail "sensorhub's bench failed" "$(cat "$WORK/sensorhub.log")"
  fi
}

source "$HERE/../../../../../../tests/embedded/watchdog_bench.sh"
