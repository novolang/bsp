#!/bin/bash
# dfu-nv into the bootloader's slot B on the nRF52832-DK: an update sent
# over RTT, swapped in, tried and confirmed, cut by resets, and reverted
# when it does not confirm; then tests/boot.sh, which leaves the board
# with the bootloader and blink.
#
#   bash tests/dfu_boot.sh                                      # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/dfu_boot.sh     # and the bench
#
# The checks are orbit/novoboot/tests/dfu_boot.sh's, which this file
# sources with the board's facts.  The J-Link takes some seconds a call,
# so the bootloader gives a trial 12 s, as tests/boot.sh's does.  The
# WDT keeps running through the probe's reset on this chip and this
# board's reset pin is not configured, so the sections that end with an
# image that feeds no watchdog wait for the WDT's own reset.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK
SLUG=nrf52832-dk
CHIP=nRF52832_xxAA
BENCH_VAR=NOVO_BENCH_DK
BOARD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXAMPLE=nrf52832_device
TIMEOUT=5000
TRIAL_MS=12000
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../novoboot/tests" && pwd)/dfu_boot.sh"
