#!/bin/bash
# A novofs image built on the host for the nRF52832-DK's data region, the
# top 32 KB of its flash, written there by `novo flash --data`, mounted
# read-only by a program on the board, read back through the probe, and
# written to by the board for the host to list.
#
#   bash tests/image.sh                                   # the host's side
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/image.sh  # and the bench
#
# The checks are tests/orbit/novofs/board_image.sh's, which this file
# sources with the board's facts.  Blink is the board's last image.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK
SLUG=nrf52832-dk
CHIP=nRF52832_xxAA
BENCH_VAR=NOVO_BENCH_DK
PROG_LO=00000000
DEVICE=1
DRIVE=0
LED_ADDR=50000504
LED_BIT=17
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)/tests/orbit/novofs/board_image.sh"
