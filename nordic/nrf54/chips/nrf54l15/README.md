# bsp-chip-nrf54l15

The chip package for the nrf54l15 chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of the nRF54L15 DK.  The package carries that board as the reference board
`boards/nrf54l15-dk/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf54l15 = "^0.1.0"
```

```sh
novo build --target=nrf54l15-dk src/main.nv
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

The Nordic nRF54L15, declared for its application core: a Cortex-M33 (`cortex_m33`) at
128 MHz (the part starts at 64 MHz) with 1524 KB of RRAM and 255 KB of RAM.  probe-rs names
the part `nRF54L15`.  The nRF54L15 DK (`boards/nrf54l15-dk/`) builds with it, and so does any
board that names `chip = "nrf54l15"`.  The chip shares the family runtime `nrf54/runtime/` of `bsp-nordic`
and the drivers in `nrf54/blocks/` and `blocks/` of that package with the nRF54LM20A
(`bsp-chip-nrf54lm20a`), and holds only what differs.

NOT RUN ON A CHIP.  No nRF54L15 board has been attached; every statement below is read from
Nordic's MDK (the SVD, the memory header and `system_nrf54l.c`, from the sdk-hal_nordic
module of NCS v3.4.1) and from Nordic's Zephyr board files for the DK, and builds are all
the package has been put through.  `planning/NRF54L15-BRING-UP.md` lists each difference
from the nRF54LM20A with its source, what only a board settles, and the sheet for the day
one arrives.

Written by hand, because the SVD does not say: the 128 MHz clock; the memory map, the whole
1524 KB of RRAM and 255 KB of RAM (a board that names a `block_region` has the region carved out of the RRAM by the build, and a board that writes its own `memory_map` replaces this one); the shorter names `UARTE20` for the
`SERIAL20` line and `CONSOLE_UARTE` for the line the family runtime's console handler
serves; the manifest's sizes, runtime budgets and erase units.  The SVD describes the
secure (`_S`) and non-secure (`_NS`) alias of every peripheral under a `GLOBAL_` name; the
chip's hooks use the secure aliases, as the application core runs in the Secure state.  The
FLPR (RISC-V) core and TrustZone's non-secure side are not described.

The console is UARTE20, the J-Link's first virtual COM port (VCOM0) on the DK; the
nRF54LM20A's is UARTE30.  The chip's HAL is `hal.gpio` over P0 (pins 0 to 6), P1 (0 to 16)
and P2 (0 to 10), `hal.timer` on the GRTC, `hal.watchdog` on WDT31, `hal.block` on the RRAM
controller over the region the board names, and the runtime's console, with hardware flow
control under `--hci-uart=physical` when the board names all four UART pins.  The pins a
hook reads are the board's, and the hook is part of the image when the board names them
(`@when(pins = "...")`); a board that names TXD and RXD only gets a value without flow
control, and a board that names neither gets a value with every pin disconnected, so a
program that logs over RTT builds on it.  `hal.i2c` and `hal.spi` answer as absent
hardware: Nordic's board files route the expansion header's SPI (SPIM22) over the pins of
VCOM0's flow control, and no pin pair for a bus is chosen without a board to try it on.

## The facts of the chip

`chip/nrf54_chip.nv` holds what the family runtime and the blocks read that differs between
this chip and the nRF54LM20A: the base addresses of CCM00, ECB00, CRACEN, its core
(0x51800000), the KMU, the glitch detector and the TAMPC, `KMU_WAIT` (false: Nordic's
SystemInit does not wait for the KMU on this chip), `L15_SYSINIT` (true: the
engineering-sample word and the workarounds of errata 31, 32 and 40 for revision 1 of the
part), and the random number generator's sample divider (241) and switch-off timer
register.  The manifest lists the directory first among its `blocks`.
`tests/build/test_nrf54_chip_facts.sh` holds each address against the peripheral
`src/chip.nv` declares from the SVD, and `nrf54/blocks/nrf54_chip.nv` of `bsp-nordic` (the module the
blocks' unit tests run against) equal to this file.

## Differences from the nRF54LM20A

The table is the package's; `planning/NRF54L15-BRING-UP.md` carries the full one with each
row's source.

| | nRF54L15 | nRF54LM20A |
| --- | --- | --- |
| RRAM, RAM | 1524 KB, 256 KB | 2036 KB, 512 KB |
| GPIO | P0.00-06, P1.00-16, P2.00-10 | P0.00-09, P1.00-31, P2.00-10, P3.00-12 |
| Console | UARTE20, line 198 | UARTE30, line 260 |
| CCM00 and AAR00, line | 0x50046000, 70 | 0x5004A000, 74 |
| ECB00, line | 0x50047000, 71 | 0x5004B000, 75 |
| CRACEN, line | 0x50048000, 72 | 0x50059000, 89 |
| CRACENCORE | 0x51800000 | 0x50010000 |
| KMU, GLITCHDET, RRAMC | 0x50045000, 0x5004B000, 0x5004B000 | 0x50049000, 0x5004E000, 0x5004E000 |
| TAMPC, line | 0x500DC000, 220 | 0x500EF000, 239 |
| RADIO, GRTC, TIMER10, DPPIC10, CLOCK, GPIO ports | the same addresses and lines | |
| USB, extra serial instances, TDM | none | USBHS, SERIAL23 and SERIAL24, TDM |
| I2S | I2S20 | none |
| SystemInit | steps for the nRF54L15 and no KMU wait | the KMU wait |
| Random number generator | INITWAITVAL 512, CLKDIV 241, SWOFFTMRVAL 0 | WARMUPPERIOD 512, SAMPLINGPERIOD 1 |
| Console line | SERIAL20, aliased `CONSOLE_UARTE` | SERIAL30, aliased `CONSOLE_UARTE` |
<!-- hand-edit chip end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf54l15_application.svd` |
| Device | `nrf54l15_application` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/nrfconnect/sdk-hal_nordic/69865c20dc4afbdd27060ad1e81af1b62d31f7af/nrfx/bsp/stable/mdk/nrf54l15_application.svd |
| SHA-256 | `b4787bb032b71c00341d5e00ad4ee64bb23bc3762879335570278a4e641ed44b` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2026, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m33`, from the SVD's `<cpu>` `CM33` |

Browse it at https://github.com/nrfconnect/sdk-hal_nordic/blob/69865c20dc4afbdd27060ad1e81af1b62d31f7af/nrfx/bsp/stable/mdk/nrf54l15_application.svd.

## What the SVD produced

181 peripherals, 5758 registers (877 of them arrays), 16793 fields, and 54
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf54l15_application.svd
novo bsp import --check orbit/bsp/nordic/nrf54/chips/nrf54l15
novo bsp import orbit/bsp/nordic/nrf54/chips/nrf54l15
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
