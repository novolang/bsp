# bsp-microbit

The board-support package for the microbit board.  `novo bsp import`
generated the chip's part of it from the vendor's SVD file; the parts
the SVD does not describe are written by hand, between `hand-edit`
lines, and kept when the package is regenerated.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The BBC micro:bit v1 as `qemu-system-arm -machine microbit` emulates
it: an nRF51822 QFAA, a Cortex-M0 (`cortex_m0`) at 16 MHz with 256 KB
of flash and 16 KB of RAM.  It is the nRF51 family's emulated board:
its image is the image a PCA10001 runs, the same family runtime, start-up
included, and the same drivers, so the PCA10001 reaches support level 1
through it.  The package describes the machine; a real micro:bit v1 has
the same chip, but none has been on the bench, so the manifest names
no probe-rs chip.

Written by hand, because the SVD does not say: the 16 MHz clock, at
which QEMU also runs the machine's TIMERs; the memory map; the pins,
from the micro:bit's schematic (led1 is ROW1 of the LED matrix, P0.13;
button1 is button A, P0.17; the UART on P0.24 and P0.25); the
manifest's alias, log transport, emulator command, sizes and scheduler
tick.  QEMU's machine honours semihosting from a Cortex-M0 image (a
`bkpt #0xAB` with `-semihosting`), so the log goes through semihosting,
as on the MPS2 machines; the machine connects UART0 to its serial port,
which `--hci-uart=physical` drives.

The family runtime is `../runtime/`, the PCA10001's: its `startup.nv`
holds the boot, SystemInit and the hooks as one impl of `ChipRuntime`,
with the scheduler's tick on TIMER1, and the board's HAL is the nRF51
drivers in `blocks/` of this package (`nrf_gpio`, `nrf_uart` and
`nrf_timer_clock`); `src/bsp.nv` names the GPIO port and TIMER0 with
`@hal` as the drivers `hal.gpio` and `hal.timer` call, and builds the
runtime's value, the UART, from its instance.  The runtime has no C
file.  QEMU's
machine models the GPIO port, UART0 and the three TIMERs, and answers
every read of the CLOCK with 1; it has no RTC.

`tests/run.sh` builds the probe, runs it under QEMU with bytes sent to
the serial port, checks every method of `embedded-hal-nv`'s handles,
and measures the line coverage of `embedded-hal-nv`'s module, the
drivers, the board's file and the family runtime's `startup.nv` on the
machine.
The SVD is Nordic's `nrf51.svd` from its MDK, as cmsis-svd-data
carries it; the copy in nrfx (`mdk/nrf51.svd`, v3.0.0) differs from it
only in its licence header's year and its line endings.

`hal.watchdog` is the chip's WDT, through `nrf_wdt`; QEMU's machine
models no WDT, so under QEMU a start reads back 0.  The family runtime
reads RESETREAS in SystemInit and answers it through
`hal.watchdog.reset_reason()`.
<!-- hand-edit board end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf51.svd` |
| Device | `nrf51` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/cmsis-svd/cmsis-svd-data/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf51.svd |
| SHA-256 | `2929d85924068b02e429b2363bfed7a632978b13158180f1dc16cae57e9ce090` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2021, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m0`, from the SVD's `<cpu>` `CM0` |

Browse it at https://github.com/cmsis-svd/cmsis-svd-data/blob/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf51.svd.

## What the SVD produced

31 peripherals, 463 registers (33 of them arrays), 1158 fields, and 25
interrupt lines, in `src/bsp.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf51.svd
novo bsp import --check orbit/bsp/nordic/nrf51/microbit
novo bsp import orbit/bsp/nordic/nrf51/microbit
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
