#!/bin/bash
# The PCA10001's (nRF51822's) watchdog: the WDT, through its driver,
# orbit/bsp/nordic/blocks/nrf_wdt.nv, which the board names with
# `@hal(watchdog)`, and the reset reason the nRF51 family runtime reads
# from RESETREAS.
#
#   bash tests/watchdog.sh                                         # builds only
#   NOVO_BENCH_NRF51=1366:0105:<serial> bash tests/watchdog.sh     # and the bench
#
# The checks are tests/embedded/watchdog_bench.sh's.  The WDT counts the
# 32.768 kHz low-frequency clock, from its RC oscillator unless a
# program starts the crystal; it cannot be stopped, its timeout cannot
# change while it runs, and a soft reset leaves it running, so the suite
# clears it before each flash (CLEAR_WATCHDOG below).


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_NRF51
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SLUG=pca10001
CHIP=nRF51822_xxAA
BENCH_VAR=NOVO_BENCH_NRF51
DRIVER="$(cd "$HERE/../../../blocks" && pwd)/nrf_wdt.nv"
DRIVER_TYPE=NrfWdt
FIRST_REASON=4
WATCHDOG_REASON=3
TIMEOUT_READ=1000
TOL_PCT=5
CAN_STOP=0
START_SAME=1
START_OTHER=0
LED_ADDR=0x50000504
LED_BIT=18
WDT_RUN_ADDR=0x40010400
WDT_RUN_BIT=0

# The chip's reset pin is its SWDIO pin, which the probe cannot pull
# while it talks to the chip, and a soft reset leaves the WDT running.
# So the chip is erased, and the WDT, unfed, resets it into the empty
# flash, which stops the WDT and starts nothing; the erase is made twice,
# in case the WDT's reset cut the first one short.  No image runs to
# clear RESETREAS's DOG bit after that reset, so the suite clears it,
# and the probe's first boot reads only the reset that starts it.
CLEAR_WATCHDOG() {
  pr erase > /dev/null 2>&1
  sleep 1.5
  pr erase > /dev/null 2>&1
  pr write b32 0x40000400 0xFFFFFFFF > /dev/null 2>&1
}

source "$HERE/../../../../../../tests/embedded/watchdog_bench.sh"
