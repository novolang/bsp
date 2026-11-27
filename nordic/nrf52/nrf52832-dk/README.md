# bsp-nrf52832-dk

The board-support package for the nrf52832-dk board.  Its chip is the package `bsp-chip-nrf52832`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Nordic nRF52832-DK (PCA10040) with an nRF52832, a Cortex-M4F
(`cortex_m4`).  probe-rs names the part `nRF52832_xxAA`.  The chip is the package
`bsp-chip-nrf52832`, which holds the peripherals, the interrupt lines, the clock, the memory map of
the whole flash and the hooks that drive them (the README of `bsp-chip-nrf52832`).  The
board's emulated form is `mps2-an386`, under the alias `nrf52-qemu`, which
boots the same nRF52 family runtime under QEMU.

Written by hand, because the SVD does not say: the LED, button and UART pins in `src/bsp.nv`,
which are the user guide's and not yet checked on a board; the manifest's alias, J-Link VID:PID,
block region and partition table.  The block region is the top 32 KB of the flash for `hal.block`,
eight blocks of 512 bytes on 0x78000 to 0x80000 as on the nRF52840-DK; the build carves it out of
the chip's memory map, so the board writes no map.  The console runs UARTE0 on the virtual COM port's pins, TXD P0.06 and RXD
P0.08, with no flow control under `--hci-uart=physical`, since the board's J-Link holds CTS high
whether or not the host opens the port with flow control (P0.07 reads 1 on a PCA10040); the
board names RTS and CTS, and the chip's console hook reads TXD and RXD only.

`embedded-hal-nv` implements its traits for the board's handles,
`BoardGpio`, `BoardUart` and `BoardTimer`, over those, so a
program written against the traits, such as
`examples/hal/blink_via_traits.nv`, builds for the board.
`tests/run.sh` checks the build, the image and the traits' build; with
`NOVO_BENCH_DK` naming the board's J-Link it also runs every method on
the board, reads back what SystemInit wrote, and measures the line
coverage of `embedded-hal-nv`'s module, `src/chip.nv` of `bsp-chip-nrf52832`, the drivers and
the family runtime's `startup.nv` there.  `tests/nvmc.sh` reads,
erases and writes the block device on the board, checks that a write
survives a reset, and measures the line coverage of the NVMC driver.
`tests/novofs.sh` puts a novofs volume on the same 32 KB through
`hal.block`'s region surface, one block per 4 KB page, and runs it
through four boots: format, write and read, a fill to the volume's
refusal, and a reset in the middle of a write by the program and
another by the probe.
<!-- hand-edit board end -->
