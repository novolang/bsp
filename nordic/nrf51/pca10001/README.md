# bsp-pca10001

The board-support package for the pca10001 board.  Its chip is the package `bsp-chip-nrf51822`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
Nordic's nRF51822 Evaluation Kit, the PCA10001, with an nRF51822 QFAA.  The chip is the
package `bsp-chip-nrf51822`, which holds the peripherals, the interrupt lines, the 16 MHz
clock, the memory map of the whole flash and the hooks that drive them (the README of `bsp-chip-nrf51822`).  The kit on the bench reads HWID 0x003C in
FICR.CONFIGID, which Nordic's compatibility matrix maps to build code G0, IC revision 2.
Its emulated form is `microbit`, QEMU's nRF51822 machine, which runs the same family
runtime and drivers.

Written by hand, because the SVD does not say: the LED, button and UART pins, from
Nordic's board file for the kit (`pca10001.h` of the nRF51 SDK) and checked on the bench;
the manifest's alias, probe, serial and block region, the top 16 KB of the flash for `hal.block`, which the
build carves out of the chip's memory map.  The console runs UART0 on the pins
the J-Link routes to its virtual COM port, with hardware flow control under
`--hci-uart=physical`.

`embedded-hal-nv` implements its traits for the board's handles over the chip's drivers.
`tests/run.sh` checks the build and the image; with `NOVO_BENCH_NRF51` naming the kit's
J-Link it also reads the chip's identification, runs every method on the board, reads back
what SystemInit wrote, and measures the line coverage of `embedded-hal-nv`'s module, the
drivers, the chip's file and the family runtime's `startup.nv` on the device.
`tests/watchdog.sh` checks the watchdog on the board; since the chip's reset pin is its
SWDIO pin, it erases the chip before each flash so the unfed WDT resets it into the empty
flash.
<!-- hand-edit board end -->
