#!/bin/bash
# The nRF5340-DK's watchdog: WDT0 of the application core, through its
# driver, orbit/bsp/nordic/blocks/nrf_wdt.nv, which the board names with
# `@hal(watchdog)`, and the reset reason the nRF53 family runtime reads
# from RESETREAS.
#
#   bash tests/watchdog.sh                                        # builds only
#   NOVO_BENCH_NRF53=1366:1065:<serial> bash tests/watchdog.sh    # and the bench
#
# The checks are tests/embedded/watchdog_bench.sh's.  The WDT counts the
# 32.768 kHz low-frequency clock, from its RC oscillator unless a
# program starts the crystal; the driver sets STOPEN, so its stop task
# stops it, and its timeout cannot change while it runs.  Each flash is
# preceded by J-Link Commander's connect, reset and halt, as the board's
# other suites do, since probe-rs cannot reset and halt the application
# core while some images run.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_NRF53
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SLUG=nrf5340-dk
CHIP=nRF5340_xxAA
BENCH_VAR=NOVO_BENCH_NRF53
DRIVER="$(cd "$HERE/../../../blocks" && pwd)/nrf_wdt.nv"
DRIVER_TYPE=NrfWdt
FIRST_REASON=4
WATCHDOG_REASON=3
TIMEOUT_READ=1000
TOL_PCT=5
CAN_STOP=1
START_SAME=1
START_OTHER=0
LED_ADDR=0x50842504
LED_BIT=28

PRE_FLASH() {
  command -v JLinkExe > /dev/null 2>&1 || return 0
  wait_probe
  printf 'r\nh\nq\n' > "$WORK/jlink.cmd"
  timeout 30 JLinkExe -SelectEmuBySN "${SEL##*:}" -device nRF5340_xxAA_APP -if SWD -speed 4000 \
    -autoconnect 1 -CommandFile "$WORK/jlink.cmd" > "$WORK/jlink.log" 2>&1 || true
}

source "$HERE/../../../../../../tests/embedded/watchdog_bench.sh"
