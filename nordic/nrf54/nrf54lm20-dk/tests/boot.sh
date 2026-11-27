#!/bin/bash
# The bootloader and the A/B layout on the nRF54LM20 DK: the bootloader in
# the first 64 KB of the RRAM, the status region after it, slot A and slot
# B 448 KB each and the swap area one 512-byte block, below the data
# region in the top 32 KB, by the [flash] table of novo.toml.
#
#   bash tests/boot.sh                                          # builds only
#   NOVO_BENCH_NRF54=1366:1068:<serial> bash tests/boot.sh      # and the bench
#
# The checks are orbit/novoboot/tests/board_boot.sh's, which this file
# sources with the board's facts.  A swap moves each 512-byte block an
# image covers through the swap block in three steps.  The suite holds the
# bench lock /tmp/novo-lm20-<serial>.lock for its whole run.  This board
# starts an image reliably with a pin reset (`nrfutil device reset`) and
# downloads with probe-rs's double buffering off, as tests/run.sh does
# (the workaround at its `boot`), so the suite does both; a slot is
# emptied by writing 0xFF over its first 8 KB, because a download of the
# whole slot takes about a minute over this probe.  The board is left with
# the bootloader and blink in slot A, and slot B erased.

SLUG=nrf54lm20-dk
CHIP=nRF54LM20A
BENCH_VAR=NOVO_BENCH_NRF54
BOARD_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LED_ADDR=500D8200
LED_BIT=22
# The J-Link takes some seconds a call, so the suite reads an image on
# trial only after the default 4 s trial is over; its main bootloader
# gives a trial 12 s.
TRIAL_MS=12000
DL_FLAGS="--verify --disable-double-buffering"
SLOT_ERASE_BYTES=8192
# The swap of the 12,800 bytes the suite moves takes 2.9 s from a reset (75 steps after the hash checks); a reset of the probe later than
# that falls in the new image's trial, which the bootloader reverts as designed.
PROBE_RESET_MAX=2.5
NRFUTIL="${NRFUTIL:-$HOME/.nrfutil/bin/nrfutil}"

BOARD_RESET() {
  "$NRFUTIL" device reset --serial-number "${NOVO_BENCH_NRF54##*:}" --reset-kind RESET_PIN
}

if [ -n "${NOVO_BENCH_NRF54:-}" ]; then
  exec 9> "/tmp/novo-lm20-${NOVO_BENCH_NRF54##*:}.lock"
  flock -w 1800 9 || { echo "the bench lock /tmp/novo-lm20-${NOVO_BENCH_NRF54##*:}.lock is held"; exit 1; }
fi

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../novoboot/tests" && pwd)/board_boot.sh"
