# bsp-chip-nrf5340

The chip package for the nrf5340 chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of the nRF5340-DK (PCA10095).  The package carries that board as the reference board
`boards/nrf5340-dk/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf5340 = "^0.1.0"
```

```sh
novo build --target=nrf5340-dk src/main.nv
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

The Nordic nRF5340, declared for its application core: a Cortex-M33 (`cortex_m33`) at
64 MHz with 1 MB of flash and 512 KB of RAM.  probe-rs names the part `nRF5340_xxAA`.  The
nRF5340-DK (`boards/nrf5340-dk/`) builds with it, and so does any board that names
`chip = "nrf5340"`.

Written by hand, because the SVD does not say: the 64 MHz clock; the memory map, the whole
1 MB of flash and 512 KB of RAM (a board that names a `block_region` has the region carved out of the flash by the build, and a board that writes its own `memory_map` replaces this one); the shorter name `UARTE0` for the `SERIAL0`
line; the manifest's sizes and runtime budgets.  The network core, TrustZone and the second
core are not described; the SVD's secure (`_S`) and non-secure (`_NS`) peripheral aliases
are both declared.  The SVD is Nordic's as cmsis-svd-data carries it, from the device
family pack v8.38.0, which describes the CryptoCell by its control block, `CRYPTOCELL_S`,
and not the register blocks behind it.

The chip's HAL is the Nordic drivers, in the two directories the manifest names under
`[chip] blocks`: the GPIO port, the UARTE and the SAADC in `blocks/` of the support package `bsp-nordic`, which
the family runtime names, the same code the nRF52 chips run, the nRF5340's own step beside
them (`nrf53_uarte`, Nordic's sequence for anomaly 44 before each UART `init`), and the
core's cycle counter in `blocks/` of the support package `bsp-arm`.  The `hal` block of `src/chip.nv` holds the
drivers `hal.gpio`, `hal.timer`, `hal.adc`, `hal.watchdog` and `hal.block` call, each named
with `@hal`: port 0 and port 1 (pins 32 to 47) through the secure aliases `P0_S` and `P1_S`,
the cycle counter at 64 MHz, the SAADC (`SAADC_S`), whose inputs 0 to 7 are AIN0 to AIN7
and 8 is the supply, VDD, the WDT and the NVMC on the block region the board names; and
UARTE0 (`UARTE0_S`) as the runtime's value, with hardware flow control under
`--hci-uart=physical` when the board names all four UART pins.  The pins a hook reads are
the board's, and the hook is part of the image when the board names them (`@when(pins =
"...")`); a board that names TXD and RXD only gets a value without flow control, and a
board that names neither gets a value with every pin disconnected, so a program that logs
over RTT builds on it.  The SVD names UARTE0's interrupt line `SERIAL0`, which the
declaration gives the shorter name `UARTE0` that the runtime's `serial_interrupt` is marked
with.

The family runtime is `nrf53/runtime/` of `bsp-nordic`, the manifest's `[chip] runtime`: its `startup.nv`
holds the boot, SystemInit and the hooks as one impl of `ChipRuntime`, which runs anomaly
44's sequence before the UARTE's init, sends a DMA transmit by the UARTE's EasyDMA and
starts the clock sources, and `Nrf53Adc`, which runs anomaly 65's STOP before the converter
is first configured.  The runtime has no C file; `hal.usb`, `hal.i2c` and `hal.spi` answer
as absent hardware.  SystemInit copies the factory trim from FICR.TRIMCNF and applies the
errata Nordic's own SystemInit applies to the chip's revision, erratum 42 among them, which
leaves the core at 64 MHz.

`hal.watchdog` is the application core's WDT0, through `nrf_wdt`, counting the 32.768 kHz
low-frequency clock: the longest timeout is 36.4 hours, and the driver sets STOPEN, so
`stop()` stops it.  The family runtime reads RESETREAS in SystemInit and answers it through
`hal.watchdog.reset_reason()`.
<!-- hand-edit chip end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf5340_application.svd` |
| Device | `nrf5340_application` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/cmsis-svd/cmsis-svd-data/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf5340_application.svd |
| SHA-256 | `b96e4c99062f791cf030f74b0d292b8bacbf38db283ba51fa5705ee654e71e84` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2021, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m33`, from the SVD's `<cpu>` `CM33` |

Browse it at https://github.com/cmsis-svd/cmsis-svd-data/blob/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf5340_application.svd.

## What the SVD produced

141 peripherals, 3747 registers (337 of them arrays), 9648 fields, and 41
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf5340_application.svd
novo bsp import --check orbit/bsp/nordic/nrf53/chips/nrf5340
novo bsp import orbit/bsp/nordic/nrf53/chips/nrf5340
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
