#!/bin/bash
# novofs on the nRF52832-DK's reserved flash region: the top 32 KB, eight
# 4 KB pages, through the board's NVMC driver and `hal.block`'s region
# surface, one novofs block per page.
#
#   bash tests/novofs.sh                                   # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/novofs.sh  # and the bench
#
# The checks are tests/orbit/novofs/board_bench.sh's, which this file
# sources with the board's facts.  The program runs no task, so it is
# built with a task table of one: the 8 KB of task stacks that frees are
# main stack, which holds the band the program paints to measure its
# depth.  Blink is the board's last image.


# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK
SLUG=nrf52832-dk
CHIP=nRF52832_xxAA
BENCH_VAR=NOVO_BENCH_DK
REGION_LO=00078000
REGION_LEN=32768
UNIT=4096
DRIVER_TY=NrfNvmc
PAINT=4864
LED_ADDR=50000504
LED_BIT=17
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)/tests/orbit/novofs/board_bench.sh"
