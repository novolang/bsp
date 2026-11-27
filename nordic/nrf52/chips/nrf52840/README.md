# bsp-chip-nrf52840

The chip package for the nrf52840 chip.  `novo bsp import --chip` generated
it from the vendor's SVD file; the parts the SVD does not describe are
written by hand, between `hand-edit` lines, and kept when the package is
regenerated.

<!-- hand-edit chip begin: what the chip is and what was written by hand -->
A program that blinks LED1 of the nRF52840-DK (PCA10056).  The package carries that board as the reference board
`boards/nrf52840-dk/`, so a project that names the package builds for it by name:

```toml
# novo.toml of the project
[dependencies]
bsp-chip-nrf52840 = "^0.1.0"
```

```sh
novo build --target=nrf52840-dk src/main.nv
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

The Nordic nRF52840: a Cortex-M4F (`cortex_m4`) with 1 MB of flash, 256 KB of RAM and a
64 MHz core.  probe-rs names the part `nRF52840_xxAA`.  The nRF52840-DK
(`boards/nrf52840-dk/`) builds with it, and so does any board that names `chip = "nrf52840"`.

Written by hand, because the SVD does not say: the 64 MHz clock; the memory map, the whole
1 MB of flash and 256 KB of RAM (a board that names a `block_region` has the region carved out of the flash by the build, and a board that writes its own `memory_map` replaces this one); the shorter names `@isr` accepts for the SVD's
combined interrupt lines (`UART0` for `UARTE0_UART0`, and so on); the manifest's sizes, runtime
budgets and erase units.  The chip's HAL is the Nordic drivers, in the directories the manifest
names under `[chip] blocks`: the GPIO port, the UARTE, the SAADC, the NVMC, the USBD and the
TIMER clock in `blocks/` of the support package `bsp-nordic` (the nRF5340-DK uses the first three too).  The family
runtime is `nrf52/runtime/` of `bsp-nordic`, the manifest's `[chip] runtime`: its `startup.nv` holds the boot,
SystemInit (the errata, the RAM priorities the radio needs and the FPU's access) and the hooks
as one impl of `ChipRuntime`, the console over UARTE0 with its EasyDMA transmit and the clock
sources; the runtime has no C.  The `hal` block of `src/chip.nv` holds the drivers `hal.gpio`,
`hal.timer`, `hal.adc`, `hal.i2c`, `hal.spi`, `hal.watchdog`, `hal.block` and `hal.usb` call,
each named with `@hal`: port 0 and port 1, TIMER1 as the microsecond clock since start-up, the
SAADC behind the family's anomaly 212 step, TWIM0 and SPIM2, the WDT, the NVMC on the block region
the board names, the USBD with the POWER block's USB regulator, the QSPI flash for a `[flash]`
table that names it (`@hal(block_external)`), and UARTE0 as the runtime's value, with hardware
flow control under `--hci-uart=physical`.  The pins a hook reads are the board's: a hook carries
`@when(pins = "...")` and is part of the image when the board names every pin, so a board with
no I2C pins builds the programs that never call `hal.i2c`, and the runtime's value is one of three:
UARTE0 with flow control when the board names the UART's four pins, without it when the board names
`uart_txd` and `uart_rxd` and neither `uart_rts` nor `uart_cts`, and with every pin disconnected
when the board names no UART pin, so a program that logs over RTT builds on a board with none.  `embedded-hal-nv` implements its
traits for the board's handles, `BoardGpio`, `BoardUart` and `BoardTimer`, over those hooks.

`hal.adc.read(ch)` is one single-ended conversion at 12 bits, 0 to
4095, against the internal 0.6 V reference with a gain of 1/6, so the
full scale is 3.6 V; `hal.adc.read_mv(ch)` is millivolts at the input.
Inputs 0 to 7 are AIN0 to AIN7 and 8 is the chip's supply, VDD, which
needs no wiring; any other input answers -1.  The converter's offset is
calibrated before the first read.  The driver's header names the
nRF52840 errata it carries, and the family runtime's impl runs
anomaly 212's workaround once before the first read.  `hal.gpio` reaches port 1 as
pins 32 to 47 (P1.00 to P1.15); a pin the chip lacks is left alone and
reads 0.

`hal.usb` is the chip's USB device on the nRF USB connector (J3), the
DK's second USB port: a full-speed device, 1915:520F, "NovoBLE" "BLE
HCI USB", whose class Linux's btusb driver binds as a Bluetooth
controller.  HCI commands arrive on endpoint 0 and `hal.usb.read_hci_cmd()`
takes them, `hal.usb.write_bulk(0x81, event)` sends an HCI event, and
endpoints 2 OUT and 2 IN carry ACL data.  Without a cable in J3 there is
no VBUS, and `hal.usb.attach()` leaves the device unconnected.  The
program calls `hal.usb.poll()` from its loop; the driver has no
interrupt handler.  The driver's header names the nRF52840 errata it
carries (171, 187 and 199) and the ones it leaves out with the reason.
`orbit/ble/src/main_usb.nv` is the HCI controller built on it.

The SVD is the nRF MDK's `nrf52840.svd` as cmsis-svd-data carries it,
from Nordic's device family pack v8.38.0.  It spells the combined
interrupt lines the way the runtime's handler names
(the board's `irq` lines in `src/bsp.nv`) do, `POWER_CLOCK` and
`UARTE0_UART0`; Nordic's later MDK releases rename them
(`CLOCK_POWER`, `UART0_UARTE0`).  The file has no APPROTECT peripheral,
which later MDK releases describe, so the declaration has none either.

`hal.i2c` is TWIM0 and `hal.spi` is SPIM2.  The pins are the board's: the nRF52840-DK
wires them to the Arduino header.  Both are polled; `write_read` is one transaction with a
repeated START; the driver moves 255 bytes at most in one transaction through a static
buffer, because EasyDMA reads RAM only.  The two instances have different identities (TWIM0
is 3 and SPIM2 is 35), so neither switches the other; TWIM0 and SPIM0, or TWIM1 and SPIM1,
share an ENABLE register, and the last one started owns the identity.  The same drivers
serve TWIM1 and SPIM0, SPIM1 and SPIM3, whose 16 and 32 MHz rates are NOT VERIFIED.

`hal.watchdog` is the chip's WDT, through `nrf_wdt`, counting the 32.768
kHz low-frequency clock: the longest timeout is 36.4 hours, and once
started nothing but a watchdog, pin or power-on reset stops it, a soft
reset included.  The family runtime reads RESETREAS in SystemInit and
answers it through `hal.watchdog.reset_reason()`.  `tests/watchdog.sh`
checks the watchdog on the board.

The SVD's QSPI block stops at the interrupt registers, so `src/chip.nv` declares the rest at
the same address as `QSPI_FULL`, with every register the driver `nrf_qspi_nor` uses (nRF52840
Product Specification § 6.19.9).

`core.rt.sleep_ms` wakes the core with no debugger attached.  The chip
stops the processor clock while the core sleeps in `wfi`, and SysTick, the
scheduler's tick, counts that clock, so the family runtime keeps the idle
task's deadline in RTC2 on the 32.768 kHz crystal (`nrf_rtc_sleep`;
[the contract](https://novo-lang.org/docs/embedded/runtime-contract.html#idle-timer)).
RTC2 and its interrupt line are the runtime's.  `tests/sleep.sh` flashes a
program that sleeps and sensorhub, lets the probe go, and reads the
board's output on the virtual COM port and its counters afterwards.  It
also times `core.rt.sleep_us` on the crystal.  Two traps in measuring a
sleep on this board: `probe-rs reset` stops the core for about 32 ms from
3.5 ms after the reset, so a program starts its sleeps no sooner than
40 ms after it, and `hal.timer` counts the chip's internal oscillator
until the crystal is started, which runs 0.8 per cent fast.

The noble Controller's radio backend for this chip is in `nrf52/blocks/` of `bsp-nordic` (the manifest's second `[chip] blocks` entry): `radio_nrf52.nv`
implements `Radio` and `Timebase` of the package `noble-radio` over the RADIO, TIMER0 and two PPI channels, `rng_nrf52.nv` is the
random number generator behind LE Rand, and `nrf52_radio.nv` holds the registers.  The board's HAL does not use them: a program that names
them loads them (`orbit/noble-examples/controller/hci_uart_nrf52_main.nv`).  The chip depends on `noble-radio` for the traits they implement.
`tests/radio_host.sh` runs their tests on the host; `planning/RADIO-BACKEND-NRF52840.md` of the novo repository records the bring-up.
<!-- hand-edit chip end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `nrf52840.svd` |
| Device | `nrf52840` (the SVD's `<name>`) |
| Source | https://raw.githubusercontent.com/cmsis-svd/cmsis-svd-data/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf52840.svd |
| SHA-256 | `058bce5cc7167edbd2372f33387eeb4e4e08b147a3ff1e2c8ec56bccdda2ba92` |
| SVD licence | BSD-3-Clause, Copyright (c) 2010 - 2021, Nordic Semiconductor ASA; the text is in `LICENSE` |
| Processor | `cortex_m4`, from the SVD's `<cpu>` `CM4` |

Browse it at https://github.com/cmsis-svd/cmsis-svd-data/blob/c65f8551e57c770344d229dcaa0bf838fa29aff4/data/Nordic/nrf52840.svd.

## What the SVD produced

73 peripherals, 1360 registers (128 of them arrays), 3824 fields, and 43
interrupt lines, in `src/chip.nv`.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh nrf52840.svd
novo bsp import --check orbit/bsp/nordic/nrf52/chips/nrf52840
novo bsp import orbit/bsp/nordic/nrf52/chips/nrf52840
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
