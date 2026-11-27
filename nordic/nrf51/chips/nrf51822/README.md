# bsp-chip-nrf51822

The chip package for the nrf51822 chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of Nordic's nRF51822 Evaluation Kit (PCA10001).  The package carries that board as the reference board
`boards/pca10001/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf51822 = "^0.1.0"
```

```sh
novo build --target=pca10001 src/main.nv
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

The Nordic nRF51822 (QFAA): a Cortex-M0 (`cortex_m0`) at 16 MHz with 256 KB of
flash and 16 KB of RAM.  probe-rs names the part `nRF51822_xxAA`.  The PCA10001
(`boards/pca10001/`) builds with it, and so does any board that names
`chip = "nrf51822"`.  The micro:bit (the `microbit` machine of `bsp-nordic`) is QEMU's nRF51822
machine and carries its own copy of the chip's text: an emulated machine is one
package, with no probe-rs part to flash.

Written by hand, because the SVD does not say: the 16 MHz clock; the memory map, the
whole 256 KB of flash and 16 KB of RAM (a board that names a `block_region` has the region carved out of the flash by the build, and a board that writes its own `memory_map` replaces this one); the manifest's sizes, the runtime
budgets and the scheduler tick.  The runtime's budgets are the SAM D21 Curiosity Nano's,
the other chip with 16 KB of RAM, and `rt_tick_cycles` is 16,000, one tick a millisecond.

The family runtime is `nrf51/runtime/` of `bsp-nordic`, the manifest's `[chip] runtime`, which the
micro:bit shares.  Its `startup.nv` holds the boot, a SystemInit that applies the errata
of the chip's revision and starts the 16 MHz crystal, and the hooks as one impl of
`ChipRuntime`.  The nRF51's core has no SysTick, so the impl overrides the chip tick and
the scheduler ticks on TIMER1, whose interrupt handler is the impl's
`chip_tick_interrupt`.  The chip's HAL is the nRF51 drivers in `blocks/` of the support package `bsp-nordic`,
which the manifest reaches under `[chip] blocks`: the GPIO port (`nrf_gpio`, the nRF52's
driver), the UART (`nrf_uart`), which the runtime names and whose receive interrupt is the
impl's `serial_interrupt`, the microsecond clock on TIMER0 (`nrf_timer_clock`), the NVMC
(`nrf_nvmc`) and the WDT (`nrf_wdt`).  The `hal` block of `src/chip.nv` holds the drivers
`hal.gpio`, `hal.timer`, `hal.watchdog` and `hal.block` call, each named with `@hal`: the
one GPIO port and TIMER0, the WDT, the NVMC on the block region the board names, and UART0
as the runtime's value, with hardware flow control under `--hci-uart=physical` when the
board names all four UART pins.  The pins a hook reads are the board's, and the hook is
part of the image when the board names them (`@when(pins = "...")`); a board that names
TXD and RXD only gets a value without flow control, and a board that names neither gets a
value with every pin disconnected, so a program that logs over RTT builds on it.  The
runtime has no C file, and the chip has no ADC driver, so `hal.adc`, `hal.usb` and
`hal.i2c` answer as absent hardware.

`hal.watchdog` is the chip's WDT, counting the 32.768 kHz low-frequency clock: the longest
timeout is 36.4 hours, and once started nothing but a watchdog, pin or power-on reset stops
it, a soft reset included.  The family runtime reads RESETREAS in SystemInit and answers it
through `hal.watchdog.reset_reason()`.

The SVD is Nordic's `nrf51.svd` from its MDK, as cmsis-svd-data carries it; the copy in
nrfx (`mdk/nrf51.svd`, v3.0.0) differs from it only in its licence header's year and its
line endings.
<!-- hand-edit chip end -->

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
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf51.svd
novo bsp import --check orbit/bsp/nordic/nrf51/chips/nrf51822
novo bsp import orbit/bsp/nordic/nrf51/chips/nrf51822
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
