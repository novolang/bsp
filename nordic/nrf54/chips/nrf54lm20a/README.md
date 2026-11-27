# bsp-chip-nrf54lm20a

The chip package for the nrf54lm20a chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of the nRF54LM20 DK.  The package carries that board as the reference board
`boards/nrf54lm20-dk/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf54lm20a = "^0.1.0"
```

```sh
novo build --target=nrf54lm20-dk src/main.nv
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

The Nordic nRF54LM20A, declared for its application core: a Cortex-M33 (`cortex_m33`) at
128 MHz (the part starts at 64 MHz) with 2036 KB of RRAM and 511 KB of RAM.  probe-rs names
the part `nRF54LM20A`.  The nRF54LM20 DK (`boards/nrf54lm20-dk/`) builds with it, and so does
any board that names `chip = "nrf54lm20a"`.  The revision 1 part (PAAA-B00) is the one
whose errata Nordic's errata sheet v1.0 lists.

Written by hand, because the SVD does not say: the 128 MHz clock; the memory map, the whole
2036 KB of RRAM and 511 KB of RAM (the top kilobyte of the 512 KB holds the VPR saved
context and the protected RAM; a board that names a `block_region` has the region carved out of the RRAM by the build, and a board that writes its own `memory_map` replaces this one); the shorter name `UARTE30` for the
`SERIAL30` line and `CONSOLE_UARTE` for the line the family runtime's console handler
serves; the manifest's sizes, runtime budgets and erase units.  The SVD describes the
secure (`_S`) and non-secure (`_NS`) alias of every peripheral under a `GLOBAL_` name; the
chip's hooks use the secure aliases, as the application core runs in the Secure state.  The
FLPR (RISC-V) core and TrustZone's non-secure side are not described.  The SVD is Nordic's,
from the sdk-hal_nordic module of NCS v3.4.1.

The chip's HAL is in the directories the manifest names under `[chip] blocks`: the nRF54
GPIO, UARTE, GRTC, RRAM controller, TWIM and SPIM drivers in `blocks/` of the support package `bsp-nordic`, and
the radio layer (`nrf54_radio`, `nrf54_dppic`) beside them, which no hook uses.  The `hal`
block of `src/chip.nv` holds the drivers: `hal.gpio` over ports P0 (pins 0 to 9), P1 (0 to
31) and P2 (0 to 10); `hal.timer` on the GRTC, whose SYSCOUNTER counts microseconds from the
16 MHz or the 32.768 kHz clock, with the GRTC's low-frequency clock set to the 32.768 kHz
crystal (the reset choice, the RC oscillator, counted 0.28 percent slow); `hal.block` on
the RRAM controller over the region the board names, which needs no erase before a write;
`hal.i2c` on TWIM22 with the chip's pull-ups on and `hal.spi` on SPIM21 with a pull-up on
MISO, both polled, with `write_read` as one transaction with a repeated START; and UARTE30
as the runtime's value, with hardware flow control under `--hci-uart=physical` when the
board names all four UART pins.  The pins a hook reads are the board's, and the hook is
part of the image when the board names them (`@when(pins = "...")`); a board that names TXD
and RXD only gets a value without flow control, and a board that names neither gets a value
with every pin disconnected, so a program that logs over RTT builds on it.  The family
runtime is `nrf54/runtime/` of `bsp-nordic`: its `startup.nv` holds the boot, SystemInit and the hooks as
one impl of `ChipRuntime`.  The runtime has no C file; `hal.adc`, `hal.usb` and the rest
answer as absent hardware.

`hal.watchdog` is WDT31's secure alias (0x50109000), the registers of the nRF5340's
watchdog with its stop task.  The chip has two, "for secure and non-secure context"
(nRF54LM20A Product Specification, 8.29): WDT30 has a secure alias only and supports
non-maskable interrupts, WDT31 has a secure and a non-secure alias.  The application core
runs in the Secure state, so either serves; the bootloader's trial takes WDT31 and leaves
WDT30 to code that supervises the application.

SystemInit opens the debug-access signals of the TAMPC.  The part boots with them closed, so
a debugger finds it locked after a pin reset or a power cycle until the firmware writes
them open; `nrfutil device recover` unlocks a part whose firmware did not.  SystemInit also
copies the factory trim from FICR.TRIMCNF, applies erratum 37, sets the load capacitance of
the two crystals from the factory trim words, enables the instruction cache, and switches
the glitch detector off, as Nordic's own SystemInit does.  It sets the CPU to 128 MHz first
and leaves the RRAM controller in its reset low-power mode; the comments at SystemInit give
the bench observations.  It also writes the main regulator's DC/DC enable as the
build's `[power] dcdc` says, which defaults to the board's `power_dcdc_default`; the enable
survives a soft reset and a reset from the debug port.

The radio layer is the register layer for the RADIO, the DPPI controllers, the PPI bridges
and the TIMER, with the LE 1M set-up the Controller's bring-up stage needs.

## The facts of the chip

The family runtime and the blocks are one source for this chip and for the nRF54L15
(`bsp-chip-nrf54l15`).  What differs between the two chips is in `chip/nrf54_chip.nv`, which the
manifest lists first among its `blocks`: the base addresses of CCM00, ECB00, CRACEN, its
core, the KMU, the glitch detector and the TAMPC, whether SystemInit waits for the KMU, and
the values the random number generator is configured with.
`tests/build/test_nrf54_chip_facts.sh` holds each address against the peripheral
`src/chip.nv` declares from the SVD.
<!-- hand-edit chip end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf54lm20a_application.svd` |
| Device | `nrf54lm20a_application` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/nrfconnect/sdk-hal_nordic/69865c20dc4afbdd27060ad1e81af1b62d31f7af/nrfx/bsp/stable/mdk/nrf54lm20a_application.svd |
| SHA-256 | `847e2de9bf06a4750620e3d582d680cc390dd58b34af1f874100c872788fd862` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2026, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m33`, from the SVD's `<cpu>` `CM33` |

Browse it at https://github.com/nrfconnect/sdk-hal_nordic/blob/69865c20dc4afbdd27060ad1e81af1b62d31f7af/nrfx/bsp/stable/mdk/nrf54lm20a_application.svd.

## What the SVD produced

211 peripherals, 7608 registers (1042 of them arrays), 23532 fields, and 60
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf54lm20a_application.svd
novo bsp import --check orbit/bsp/nordic/nrf54/chips/nrf54lm20a
novo bsp import orbit/bsp/nordic/nrf54/chips/nrf54lm20a
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
