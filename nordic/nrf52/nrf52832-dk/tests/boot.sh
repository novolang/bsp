#!/bin/bash
# The bootloader and the A/B layout on the nRF52832-DK: the bootloader
# in the first 64 KB, the status region in the page after it, slot A and
# slot B 51 pages each and the swap area one page, below the data region
# in the top 32 KB, by the [flash] table of novo.toml.
#
#   bash tests/boot.sh                                          # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/boot.sh         # and the bench
#
# The checks are orbit/novoboot/tests/board_boot.sh's, which this file
# sources with the board's facts.  A swap moves each 4 KB page an image
# covers through the swap page in three steps.  The WDT keeps running
# through the probe's reset, so the suite lets a WDT a trial left
# running reset the board once after blink, the board's last image.  The board is left with the bootloader
# and blink in slot A, and slot B erased.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK
SLUG=nrf52832-dk
CHIP=nRF52832_xxAA
BENCH_VAR=NOVO_BENCH_DK
BOARD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LED_ADDR=50000504
LED_BIT=17
# The J-Link takes some seconds a call, so the suite reads an image on
# trial only after the default 4 s trial is over; its main bootloader
# gives a trial 12 s.
TRIAL_MS=12000

# A soft reset, which is the debugger's reset here, leaves the WDT
# running, and this board's reset pin is not configured (UICR
# PSELRESET is erased), so only the WDT's own reset stops it.  Blink
# does not feed it: a WDT a trial left running resets the board once,
# and the bootloader starts blink again with none running.  The suite
# waits for that when RUNSTATUS says the WDT runs.
SETTLE_WATCHDOG() {
  local run
  run=$(pr read b32 0x40010400 1 2> /dev/null | awk '{print $2}' | tail -1)
  if [ -n "$run" ] && [ "$(( 16#$run & 1 ))" = 1 ]; then
    sleep $(( TRIAL_MS / 1000 + 2 ))
  fi
}

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../novoboot/tests" && pwd)/board_boot.sh"
