# bsp-chip-nrf52832

The chip package for the nrf52832 chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of the nRF52832-DK (PCA10040).  The package carries that board as the reference board
`boards/nrf52832-dk/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf52832 = "^0.1.0"
```

```sh
novo build --target=nrf52832-dk src/main.nv
```

```novo ignore
use core.rt

@tier(embedded)
fn led_task() [hw, time]
    let LED = bsp.board.led1()
    hal.gpio.mode(LED, 1)
    var i = 0
    loop
        hal.gpio.set(LED, i % 2)
        core.rt.sleep_ms(500)
        i = i + 1

fn main() [hw, time]
    bsp.board.init()
    core.rt.spawn(led_task)
    core.rt.run()
```

The Nordic nRF52832: a Cortex-M4F (`cortex_m4`) with 512 KB of flash, 64 KB of RAM and a
64 MHz core.  probe-rs names the part `nRF52832_xxAA`.  The nRF52832-DK
(`boards/nrf52832-dk/`) builds with it, and so does any board that names `chip = "nrf52832"`.

Written by hand, because the SVD does not say: the 64 MHz clock; the memory map, the whole
512 KB of flash and 64 KB of RAM (a board that names a `block_region` has the region carved out of the flash by the build, and a board that writes its own `memory_map` replaces this one); the shorter names `@isr` accepts for the SVD's
combined interrupt lines; the manifest's sizes, runtime budgets and erase units.  The chip's
HAL is the Nordic drivers, in the directory the manifest names under `[chip] blocks`: the GPIO
port, the UARTE, the SAADC, the NVMC and the TIMER clock in `blocks/` of the support package `bsp-nordic`, the
same code the nRF52840 chip uses.  The family runtime is `nrf52/runtime/` of `bsp-nordic`, the manifest's
`[chip] runtime`, which the nRF52840 shares: its `startup.nv` holds the boot, SystemInit and
the hooks as one impl of `ChipRuntime`, the console over UARTE0 with its EasyDMA transmit and
the clock sources.  The `hal` block of `src/chip.nv` holds the drivers `hal.gpio`, `hal.timer`,
`hal.adc`, `hal.watchdog` and `hal.block` call, each named with `@hal`: port 0, TIMER1 as the
microsecond clock since start-up, the SAADC, which reads as on the nRF52840 (inputs 0 to 7 are
AIN0 to AIN7 and 8 is the supply), the WDT, the NVMC on the block region the board names, and
UARTE0 as the runtime's value, with no flow control under `--hci-uart=physical`: the pins a
hook reads are the board's, and the hook is part of the image when the board names them
(`@when(pins = "...")`); a board that names neither `uart_txd` nor `uart_rxd` gets a value with
every pin disconnected, so a program that logs over RTT builds on it.  The nRF52832's SAADC sits at the same base, 0x40007000, with the same
registers at the same offsets, and the driver carries the nRF52832's errata as well as the
nRF52840's, with anomaly 212's workaround in the family runtime's `Nrf52Adc`.  The chip has no
port 1, so `hal.gpio` leaves a pin numbered 32 or more alone, and it reads 0.

The WDT, which nothing stops once started but a reset, and which a soft reset, the debugger's
among them, leaves running.

Nordic's SVD for the part is the nRF MDK's `nrf52.svd` (device
`nrf52`) as cmsis-svd-data carries it, from Nordic's device family pack
v8.38.0.  It spells the combined interrupt lines the way the runtime's
handler names do, and has no APPROTECT peripheral; the nrf52840 chip
package gives the detail.
<!-- hand-edit chip end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf52.svd` |
| Device | `nrf52` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/cmsis-svd/cmsis-svd-data/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf52.svd |
| SHA-256 | `858b03537704e74ce482d2429354f549786f04b20df15654ae15f213627392bf` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2021, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m4`, from the SVD's `<cpu>` `CM4` |

Browse it at https://github.com/cmsis-svd/cmsis-svd-data/blob/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf52.svd.

## What the SVD produced

65 peripherals, 1082 registers (103 of them arrays), 2918 fields, and 37
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf52.svd
novo bsp import --check orbit/bsp/nordic/nrf52/chips/nrf52832
novo bsp import orbit/bsp/nordic/nrf52/chips/nrf52832
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
