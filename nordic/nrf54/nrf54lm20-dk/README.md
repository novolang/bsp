# bsp-nrf54lm20-dk

The board-support package for the nrf54lm20-dk board.  Its chip is the package `bsp-chip-nrf54lm20a`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Nordic nRF54LM20 DK (PCA10184).  The chip is the package `bsp-chip-nrf54lm20a`, which holds
the peripherals, the interrupt lines, the clock, the memory map of the whole RRAM, the
chip's facts and the hooks that drive them (the README of `bsp-chip-nrf54lm20a`).
The nRF54L15 DK (the board `nrf54l15-dk` of `bsp-chip-nrf54l15`) is a second chip of the same
family and shares the family runtime and the drivers.

Written by hand, because the SVD does not say: the LED, button and debug-UART pins; the
manifest's alias, probe, block region, `[flash]` table and DC/DC default.  The block region is
the top 32 KB of the RRAM for `hal.block`, 64 blocks of 512 bytes from 0x1F5000, which the build
carves out of the chip's memory map.

The console is UARTE30 on P0.06 to P0.09, the J-Link's first virtual COM port (VCOM0).
`hal.i2c` is TWIM22 on SDA P1.03 and SCL P1.04 and `hal.spi` is SPIM21 on SCK P1.07, MOSI
P1.06 and MISO P1.05, both on the expansion board header since the DK has no I2C or SPI
header of its own; nothing is on these pins, and a program that reads a chip wires it
there.  The LEDs are active high and buffered by a transistor that the nPM1300 powers.  The
board's regulator is the DC/DC converter: the Controller on this board took 29 of 29
CONNECT_INDs on it and kept T_IFS inside 150 +/- 2 us on LE 1M, LE 2M and LE Coded
(docs/embedded/power.md).

The board has a `[flash]` table, so `--role=bootloader` and `--role=application` build for
it ([the bootloader](https://novo-lang.org/docs/embedded/bootloader.html)): the bootloader in the
first 64 KB, the status region (0x10000, 12 KB), slot A at 0x13000 and slot B at 0x83000 of
448 KB each (896 blocks), the swap area one block, and the data region the top 32 KB.  Every
512-byte block is an erase unit: the driver's `erase` writes 0xFF into it, and `at_region`
rebuilds the driver on a slot for `hal.boot`.  The image header is 2 KB, the alignment of
the chip's vector table.  `tests/boot.sh` runs the bootloader's bench on the DK
(`NOVO_BENCH_NRF54=1366:1068:<serial>`), starting each image with a pin reset and
downloading with probe-rs's double buffering off, as `tests/run.sh` does.

`tests/radio_tx.nv` sends an ADV_NONCONN_IND on the three advertising channels at GRTC
compare times and reports the ramp-up, the timing against the compare and the interrupt
latency it measured; `tests/radio_rx.nv` listens on them and counts the packets whose CRC
matched.  `tests/bus.sh` runs the TWIM and SPIM drivers on the board with nothing wired to
them: every address answers a NACK, the lines idle high, MISO reads through its pull, the
byte counts and the times of a transfer at each rate, and the line coverage of the two
drivers.  A chip on the I2C bus and a loopback from MOSI to MISO are NOT part of that suite.

`tests/run.sh` checks the build, and with `NOVO_BENCH_NRF54` naming the board's J-Link
(`1366:1068:<serial>`) it runs the probes on the board, and the Controller's HCI over UART
image of `orbit/ble/rig` driven by a Host on the PC through VCOM0.  The bench flow flashes
with `probe-rs download --verify` and starts each image with a pin reset (`nrfutil device
reset --reset-kind RESET_PIN`), then attaches with `probe-rs attach`.  A download without
`--verify` left some words of the RRAM different from the image in four of five runs of one
58 KB image, and an image with a wrong word faulted the core when it reached it; the suite
makes a download again when the read-back differs and reports how many starts it lost.
`nrfutil device program` of the image as an Intel hex file programmed the same image without
a difference.
<!-- hand-edit board end -->
