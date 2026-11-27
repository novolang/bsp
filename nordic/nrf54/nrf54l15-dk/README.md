# bsp-nrf54l15-dk

The board-support package for the nrf54l15-dk board.  Its chip is the package `bsp-chip-nrf54l15`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Nordic nRF54L15 DK (PCA10156).  The chip is the package `bsp-chip-nrf54l15`, which holds
the peripherals, the interrupt lines, the clock, the memory map of the whole RRAM, the
chip's facts and the hooks that drive them (the README of `bsp-chip-nrf54l15`).
The package is the nRF54LM20 DK's (the board `nrf54lm20-dk` of `bsp-chip-nrf54lm20a`) for a
second chip of the same family: both boards share the family runtime `nrf54/runtime/` and the
drivers in `nrf54/blocks/` and `blocks/` of `bsp-nordic`, and each holds what the board has.

NOT RUN ON A CHIP: see the chip's README.

Written by hand, because the SVD does not say: the LED, button and debug-UART pins; the
manifest's alias, probe, block region, `[flash]` table and DC/DC default.  The block region is
the top 32 KB of the RRAM for `hal.block`, 64 blocks of 512 bytes from 0x175000, which the build
carves out of the chip's memory map.  The `[flash]` table is the nRF54LM20 DK's layout with the data
region at the top of the smaller RRAM.

The console is UARTE20 on P1.04 to P1.07, the J-Link's first virtual COM port (VCOM0) on
this board.  The DK's other UART, UARTE30 on P0.00 to P0.03, is VCOM1.  The board's pins
are the DK's: the LEDs on P2.09, P1.10, P2.07 and P1.14 (active high), the buttons on P1.13,
P1.09, P1.08 and P0.04 (active low, the chip's pull-up), as Nordic's Zephyr board files give
them.  The DK's MX25R6435F external flash on SPIM00 (SCK P2.01, MOSI P2.02, MISO P2.04, CS
P2.05, RESET P2.00) has no driver here.  Channel Sounding sees one antenna and no switch.
<!-- hand-edit board end -->
