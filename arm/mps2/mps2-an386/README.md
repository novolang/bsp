# bsp-mps2-an386

The board-support package for the mps2-an386 board.  `novo bsp import`
generated the chip's part of it from the vendor's SVD file; the parts
the SVD does not describe are written by hand, between `hand-edit`
lines, and kept when the package is regenerated.

<!-- hand-edit board begin: what the board is and what was written by hand -->
The Arm MPS2 AN386 as `qemu-system-arm -machine mps2-an386` emulates
it: a Cortex-M4 (`cortex_m4`) with CMSDK peripherals.  The embedded
tests run on it, under the alias `nrf52-qemu`, which is the emulated
form of the nRF52 boards.  The machine's family runtime, its vector
table, SystemInit and its impl of ChipRuntime, all in novo-lang, is
`../runtime/an386/`, which the manifest names with `[bsp] runtime`.  There is no silicon, so the
manifest names no probe-rs chip.

Arm publishes an SVD for the machine's device, `CMSDK_CM4_FP` (the
Cortex-M4 with its FPU on the MPS2 board), in the V2M-MPS2 Cortex-M
board-support pack; the table below names the pack and the file in it.
cmsis-svd-data carries no file for this device; the SVD comes from
Arm's pack.

Written by hand, because the SVD does not say, or says something the
machine does not do: the 25 MHz clock QEMU models; the memory map, the
nRF52840's sizes inside the machine's larger memories; the runtime
directory; led1, the nRF52840-DK's pin; the interrupt lines, the four
measured on the machine, under the names the runtime uses (the SVD
calls the UART lines UART0_RX and UART0_TX); the manifest's alias, log
transport and emulator command.

The drivers `hal.gpio`, `hal.timer`, `hal.spi` and `hal.block` call
are the machine's, in `blocks/` of this package (`mps2_gpio`,
`mps2_clock`, `pl022_spi` and `semihost_block`), which the `hal` block
of `src/bsp.nv` names with `@hal`.  `hal.spi` is the first of the
machine's five PL022 SSP controllers, at 0x40020000, in its loop-back
mode: QEMU models no device on the bus, so each byte read is the byte
sent.  `hal.block` is 64 blocks of 512 bytes in `novo_block.img`, a
file in the directory QEMU runs in, over semihosting.  The machine has
no I2C driver.  The same block gives the runtime its console's UART,
CMSDK UART0 at 0x40004000 on interrupt line 0, through the driver
`cmsdk_uart`, in the `@chip_runtime` function: the log goes out over
semihosting, and the console's reads come from UART0, which
`-nographic` connects to the terminal.  Beside the imported files, the
package holds `tests/`, which run the board under QEMU.

`hal.watchdog` is the machine's CMSDK APB watchdog at 0x40008000,
counting the 25 MHz board clock, through `cmsdk_watchdog`: the longest
timeout is 343 s, the watchdog can be stopped, and its first expiry
raises the NMI, so a program that stops feeding stops at half the
timeout and the machine resets at the timeout.  The machine records no
reset reason, so `hal.watchdog.reset_reason()` answers 0.
`tests/watchdog.sh` runs the watchdog under QEMU.
<!-- hand-edit board end -->

## Where the declaration came from

| | |
| --- | --- |
| SVD file | `CMSDK_CM4_FP.svd` |
| Device | `CMSDK_CM4_FP` (the SVD's `<name>`) |
| Source | https://www.keil.com/pack/Keil.V2M-MPS2_CMx_BSP.1.8.2.pack#SVD/CMSDK_CM4_FP.svd |
| SHA-256 | `758c0e6c4a477aeae432f00b1df4563edf87952ea6cb8c2226be7a5b05d04b2e` |
| Processor | `cortex_m4`, from the SVD's `<cpu>` `CM4` |

Browse it at https://www.keil.arm.com/packs/v2m-mps2_cmx_bsp-keil/.

## What the SVD produced

16 peripherals, 133 registers (0 of them arrays) and 252 fields, in
`src/bsp.nv`.  The SVD's 13 interrupt lines are not used: the
declaration's lines are written by hand, in the `irq` block.

## Regenerating

The SVD is looked up by its file name in `~/.novo/cache/svd/` (or in
`$NOVO_SVD_CACHE`); `scripts/fetch-svd.sh` downloads it there and
checks it against the SHA-256 above.

```sh
bash scripts/fetch-svd.sh CMSDK_CM4_FP.svd
novo bsp import --check orbit/bsp/arm/mps2/mps2-an386
novo bsp import orbit/bsp/arm/mps2/mps2-an386
```

The first command reports whether the package matches a fresh import;
the second rewrites it, keeping the hand-edit blocks, and prints how
many lines changed.
