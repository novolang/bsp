# bsp-nordic

The support package of the Nordic chips.  A program for an nRF52, nRF53 or nRF54 board reaches it through the
chip package its board names, and the program is the one the chip package's README shows:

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

```toml
# novo.toml of the project: the chip package depends on bsp-nordic, so the project names only the chip
[dependencies]
bsp-chip-nrf52840 = "^0.1.0"
```

```sh
novo build --target=nrf52840-dk src/main.nv
```

The build links the modules the board's `use` lines name and no others: the GPIO port, the UARTE, the clock and
whatever else the program reaches, from the directories below.

## What the package holds

| Directory | Holds |
|---|---|
| `blocks/` | the drivers every family uses: the GPIO port (`nrf_gpio`), the UARTE and UART, the SAADC, the NVMC, the TIMER and RTC clocks, the TWIM, SPIM and QSPI drivers, the WDT, the USBD, and the nRF53 and nRF54 variants of them |
| `nrf51/`, `nrf52/`, `nrf53/`, `nrf54/` | each family's `runtime/` (`runtime.toml`, `startup.nv`, `power.toml`), the family's own `blocks/` where it has any (the radio backends of the nRF52 and nRF54, the nRF54 chip facts) |
| `nrf51/microbit/` | the machine QEMU emulates as the BBC micro:bit v1: a `[bsp]` table with its chip inline, built with `novo build --target=microbit` from the novo-lang repository's catalogue |

A chip package reads a directory of this package as `<package>:<path>`: `blocks = ["bsp-nordic:blocks",
"bsp-nordic:nrf52/blocks"]` and `runtime = "bsp-nordic:nrf52/runtime"` in the `[chip]` table of
`bsp-chip-nrf52840`.  The chips, the boards and `tests/` of the novo-lang repository stand beside these
directories there and are not part of this package.

## The chip packages

| Chip package | Family | Reference board |
|---|---|---|
| `bsp-chip-nrf51822` | `nrf51` | `pca10001` |
| `bsp-chip-nrf52832` | `nrf52` | `nrf52832-dk` |
| `bsp-chip-nrf52840` | `nrf52` | `nrf52840-dk` |
| `bsp-chip-nrf5340` | `nrf53` | `nrf5340-dk` |
| `bsp-chip-nrf54l15` | `nrf54` | `nrf54l15-dk` |
| `bsp-chip-nrf54lm20a` | `nrf54` | `nrf54lm20-dk` |

The nRF5340 and the two nRF54 chips also read `blocks/` of `bsp-arm`, the Cortex-M cycle-counter driver.

## Versions

A driver or a runtime changes in a patch when its behaviour does and in a minor when a name a chip, a board or a
program uses is renamed or removed.  Each chip package names the range of this package it was written for, so a
chip keeps the drivers it was built with until its own range admits the next release.

## Licence

The hand-written drivers and runtimes are Apache-2.0 (`LICENSE`).  The declaration of the `microbit` machine,
`nrf51/microbit/src/bsp.nv`, is generated from Nordic Semiconductor ASA's `nrf51.svd`, which Nordic licenses
under BSD-3-Clause; `LICENSE` reproduces the text.
