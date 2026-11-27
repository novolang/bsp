# bsp-nrf52840-dk

The board-support package for the nrf52840-dk board.  Its chip is the package `bsp-chip-nrf52840`: the peripherals, the interrupt lines, the memory
map and the hooks.  This package holds the board's own: the pins in
`src/bsp.nv`, and the probe and the partition table in `novo.toml`.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Nordic nRF52840-DK (PCA10056) with an nRF52840, a Cortex-M4F
(`cortex_m4`).  probe-rs names the part `nRF52840_xxAA`.  The chip is the package
`bsp-chip-nrf52840`, which holds the peripherals, the interrupt lines, the clock, the memory
map of the whole flash and the hooks that drive them (the README of `bsp-chip-nrf52840`).

Written by hand, because the SVD does not say: the LED, button and UART pins in `src/bsp.nv`
(the four LEDs and buttons on port 0, the UART0 pins routed to the J-Link's virtual COM
port, the I2C and SPI pins of the Arduino header and the QSPI pins of the flash part); the
manifest's aliases, J-Link VID:PID, block region and partition table.  The block region, the top 32 KB of
the flash for `hal.block`, is carved out of the chip's memory map by the build, so the board writes no map.  The `hal`
hooks that read these pins are the chip's, tagged `@when(pins = "...")`.

Beside the imported files, the package holds `tests/`.  `tests/run.sh`
builds every method of the handles for the board, and with
`NOVO_BENCH_DK` naming the board's J-Link runs them on it, reads back
what SystemInit wrote, and measures the line coverage of
`embedded-hal-nv`'s module, `src/chip.nv` of `bsp-chip-nrf52840`, the drivers and the family
runtime's `startup.nv`.  `tests/adc.sh` reads the supply three times on the board.
`tests/nvmc.sh` reads, erases and writes the block device on the board,
checks that a write survives a reset, and measures the line coverage of
the NVMC driver.  `tests/usb.sh` checks the USBD driver's descriptors
and the bring-up on the board, and with a cable in J3 lets the host
enumerate the device, answers btusb's first HCI commands, sends the
standard requests and echoes a line over endpoint 2 through usbfs
(`tests/usb_host.py`, which needs the board's udev rules), and measures
the driver's line coverage.

The DK carries an 8 MB MX25R6435F flash on its QSPI (P0.17 chip select,
P0.19 clock, P0.20 to P0.23 data), which the manifest lists as
`external_flash`.  A `[flash]` table that puts `data` on it
(`data = { device = "mx25r6435f", start = ..., bytes = ... }`) makes
`hal.block` the QSPI driver the board names with `@hal(block_external)`,
`nrf_qspi_nor`, and leaves `hal.boot` on the NVMC; the board's own table
keeps the data in the chip's flash, so every program of the board that does
not carry such a table builds as before.  The SVD's QSPI block stops at the
interrupt registers, so the chip's `src/chip.nv` declares the rest at the same address as
`QSPI_FULL`.  `tests/external_data/` is the project that carries the table:
256 KB at 4 MB into the part, with the 32 KB the chip's flash gave up taken by
the two slots (119 pages each in place of 115).  `tests/qspi_host.sh` runs
the part's rules over a simulated part on the host, and `tests/qspi.sh`
builds the project, and with `NOVO_BENCH_DK` runs the driver on the board,
checks its refusals, a write across the boundary of two sectors and a
write that survives a reset, and measures the line coverage of
`nrf_qspi_nor.nv`.  The part answers C2 28 17, and the rates measured on the
board, with the core at 64 MHz and the interface at 8 MHz, are: an erase of one
4 KB sector holds the core for 86 to 95 ms, a block's write (the erase of its
sector and the program of its 512 bytes) for 100 to 107 ms, the program alone
24.2 ms for 512 bytes (21 kB/s), and a read of 512 bytes 11.2 ms (45 kB/s); the
driver is polled, so the core waits for each.  The SMP device program of mcumgr-nv
(`examples/nrf52840_external`) serves the volume on the part: a file written with
`novo update --serial file up` reads back after a reset of the board, and a data image
made by `novofs-tools mk --target=nrf52840-dk` (262,144 bytes) is written to the part by
`novo update --serial data`, run from the project's folder, in 48 s (5.4 kB/s).  The
bootloader for the table is 30,612 bytes and the program 99,872 bytes of flash.

The part can also hold the update.  `tests/staged_slot/` is a project whose table is the staged layout
([the manifest page](https://novo-lang.org/docs/manifest.html#flash-staged)): slot A is the 239 pages above the
bootloader and the status region (956 KB, from 115 pages), the update is staged in the first 956 KB of the part, the
backup of slot A is the 956 KB from 1 MB, and the data keeps the 256 KB at 4 MB.  The manifest names the window the
chip maps the part at, `external_window = 0x12000000`; the core reads the staged slot and the backup there, and
`hal.boot` writes them through the same driver (`NrfQspiNor.at_region`).  The bootloader for the table is
`orbit/novoboot/staged/staged.nv`, 37,292 bytes against the A/B bootloader's 30,612, and the SMP device program that
serves it is `examples/nrf52840_staged` of mcumgr-nv.  `tests/staged_slot/src/boot_ops.nv`, built in the project, is the probe
of `hal.boot` on the part, and `tests/staged.sh` builds the project's programs and the bootloaders and, with
`NOVO_BENCH_DK` and `MCUMGR_STAGED`, runs the update, the revert, the cuts and the signing rows on the board.
With `STAGED_WIRE=usb` and `MCUMGR_STAGED` naming `examples/nrf52840_usb` the rows run over the chip's own USB port, the
CDC-ACM function that `usbnrf` of usb-nv presents on J3 (the short edge), and the J-Link's serial port carries nothing: the
program enumerates a second or two after each reset as `/dev/serial/by-id/usb-novo-lang_nRF52840_SMP_0001-if00`, and the
script waits for it.  The probe's RTT attach can read the control block a program left in RAM before the new program has
written its own, and then shows the old program's lines; `tests/staged.sh` runs the probe of `hal.boot` again, up to three
times, until its last line is read.

Bench rule: the probe's mass-storage function must be off for SMP over the J-Link's serial port.  With the function on, the
VCOM's endpoints are the 64-byte ones: the port forwards a write of at most 64 bytes, a longer packet reads back with the
function's status wrapper (`USBS`) in it, and a longer write made while the probe is also sending took the probe off the USB bus
once (the filing is in the novo-lang repository under `bugs/embedded-runtime/closed/`).
SEGGER's [J-Link OB page](https://kb.segger.com/J-Link_OB) says the mass-storage function shares the endpoints and gives
`MSDDisable` in J-Link Commander, then a power cycle of the probe (`MSDEnable` restores it).  With the function off the probe
presents as 1366:1024 in place of 1366:1025 (the manifest lists both), the VCOM has 512-byte endpoints, and the matrix of
`tests/vcom_matrix.py` against `tests/uart_echo_poll.nv` on the chip echoed every case whole: writes of 65 to 4,096 bytes, in one
piece and in pieces, with flow control on and off, and a 200-byte write among echo traffic, with the probe on the bus after each.
The chip's own USB port (CDC-ACM, `tests/staged.sh` with `STAGED_WIRE=usb`) needs nothing of the probe, and a program that
carries SMP traffic may use it to leave the probe's port for flashing and RTT.
<!-- hand-edit board end -->
