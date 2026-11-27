# bsp-nrf5340-dk

The board-support package for the nrf5340-dk board.  Its chip is the package `bsp-chip-nrf5340`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Nordic nRF5340-DK (PCA10095), declared for the nRF5340's application core.  The chip is
the package `bsp-chip-nrf5340`, which holds the peripherals, the interrupt lines, the clock,
the memory map of the whole flash and the hooks that drive them (the README of `bsp-chip-nrf5340`).

Written by hand, because the SVD does not say: the LED, button and debug-UART pins, the debug
UART being VCOM0 of the on-board J-Link; the manifest's alias, J-Link VID:PID and block region,
the top 32 KB of the flash for `hal.block`, eight blocks on 0xF8000 to 0x100000, which the build
carves out of the chip's memory map.

`embedded-hal-nv` implements its traits for the board's handles, `BoardGpio`, `BoardUart`
and `BoardTimer`, over the chip's drivers, so a program written against the traits, such as
`examples/hal/blink_via_traits.nv`, builds for the board.  The manifest names the package by
version and `novo.lock` pins the release.  `tests/run.sh` checks the build, the image and
the traits' build; with `NOVO_BENCH_NRF53` naming the board's J-Link it also runs every
method on the board, reads back what SystemInit wrote, and measures the line coverage of
`embedded-hal-nv`'s module, `src/chip.nv` of `bsp-chip-nrf5340`, the drivers and the family
runtime's `startup.nv` there.  The emulated mps2-an505 runs the machine's own HAL, not this
board's.  `tests/watchdog.sh` checks the watchdog on the board.
<!-- hand-edit board end -->
