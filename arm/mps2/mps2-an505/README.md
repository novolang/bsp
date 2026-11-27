# bsp-mps2-an505

The board-support package for the mps2-an505 board.  `novo bsp import`
generated the chip's part of it from the vendor's SVD file; the parts
the SVD does not describe are written by hand, between `hand-edit`
lines, and kept when the package is regenerated.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Arm MPS2 AN505 as `qemu-system-arm -machine mps2-an505` emulates
it: a Cortex-M33 (`cortex_m33`, ARMv8-M Mainline) in Arm's IoT Kit
subsystem with CMSDK peripherals.  It stands in for the nRF5340-DK's
application core under the alias `nrf53-qemu`: the same processor.
The machine's family runtime, its vector table, SystemInit and its
impl of ChipRuntime, all in novo-lang, is `../runtime/an505/`, which
the manifest names with `[bsp] runtime`.  There is no silicon, so the manifest names no
probe-rs chip.

Arm publishes an SVD for the machine's device, `IOTKit_CM33`, in the
V2M-MPS2 IoT Kit board-support pack; the table below names the pack
and the file in it.  cmsis-svd-data carries no file for this device;
the SVD comes from Arm's pack.  It declares each peripheral twice, at its
non-secure and its secure (`_SECURE`) address, and both are imported.
Its UART2 gives its base address as `40202000` with no `0x`, which
the SVD format reads as a decimal number, so the declaration places
UART2 at 0x2656F10; the other UARTs are at 0x40200000 + 0x1000 × n,
and UART2 is at 0x40202000 on the machine.  Nothing in the package
uses UART2.

Written by hand, because the SVD does not say, or says something the
machine does not do: the 20 MHz clock QEMU models; the memory map,
the nRF5340's sizes in the secure aliases of the machine's memories;
the runtime directory; led1, the nRF5340-DK's pin; the interrupt
lines, the two measured on the machine (the SVD puts UART0's receive
line at 32, and the machine raises it at 33); the manifest's alias,
log transport and emulator command.

The drivers `hal.gpio`, `hal.timer` and `hal.block` call are the
machine's, in `blocks/` of this package (`mps2_gpio`, `mps2_clock` and
`semihost_block`), which the `hal` block of `src/bsp.nv` names with
`@hal`; `hal.block` is 64 blocks of 512 bytes in `novo_block.img`, a
file in the directory QEMU runs in, over semihosting.  The same block
gives the runtime its console's UART, CMSDK UART0 at its secure alias
0x50200000 on interrupt line 33, through the driver `cmsdk_uart`, in
the `@chip_runtime` function.
embedded-hal-nv implements its traits for the board's handles,
`BoardGpio`, `BoardUart` and `BoardTimer`, each method forwarding to
those drivers.  Beside
the imported files, the package holds `tests/`, which run the handles
under QEMU.

`hal.watchdog` is the SSE-200's secure CMSDK APB watchdog at 0x50081000,
counting the 20 MHz board clock, through `cmsdk_watchdog`: the longest
timeout is 429 s, the watchdog can be stopped, and its first expiry
raises the NMI, so a program that stops feeding stops at half the
timeout and the machine resets at the timeout.  The machine records no
reset reason, so `hal.watchdog.reset_reason()` answers 0.
`tests/watchdog.sh` runs the watchdog under QEMU.
<!-- hand-edit board end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `IOTKit_CM33.svd` |
| Device | `IOTKit_CM33` (the SVD's `<name>`) |
| Source | https://www.keil.com/pack/Keil.V2M-MPS2_IOTKit_BSP.1.5.2.pack#SVD/IOTKit_CM33.svd |
| SHA-256 | `9a8658c83d210119036fde2f1f093653fa6d5f2357c0f7f9db3001d380bd54fd` |
| Processor | `cortex_m33`, from the SVD's `<cpu>` `CM33` |

Browse it at https://www.keil.arm.com/packs/v2m-mps2_iotkit_bsp-keil/.

## What the SVD produced

63 peripherals, 668 registers (12 of them arrays) and 1132 fields, in
`src/bsp.nv`.  The SVD's 94 interrupt lines are not used: the
declaration's lines are written by hand, in the `irq` block.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh IOTKit_CM33.svd
novo bsp import --check orbit/bsp/arm/mps2/mps2-an505
novo bsp import orbit/bsp/arm/mps2/mps2-an505
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
