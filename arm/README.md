# bsp-arm

The support package of the Cortex-M cores and the Arm MPS2 machines.  A program for an nRF5340 or an nRF54 board reaches
it through the chip package its board names; the chip's family runtime times the program with the core's cycle counter,
`dwt_clock` of this package, and the program is the one the chip package's README shows:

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
# novo.toml of the project: the chip package depends on bsp-arm and bsp-nordic
[dependencies]
bsp-chip-nrf5340 = "^0.1.0"
```

```sh
novo build --target=nrf5340-dk src/main.nv
```

## What the package holds

| Directory | Holds |
|---|---|
| `blocks/` | `dwt_clock` (the Cortex-M cycle counter), and the drivers of the MPS2 machines: `cmsdk_uart`, `cmsdk_watchdog`, `mps2_clock`, `mps2_gpio`, `pl022_spi`, `semihost_block` |
| `mps2/runtime/` | the family runtimes of the two machines, `an386` and `an505` |
| `mps2/mps2-an386/`, `mps2/mps2-an505/` | the machines QEMU emulates as the MPS2 AN386 (Cortex-M4) and the AN505 (Cortex-M33), each a `[bsp]` table with its chip inline, which stand in for an nRF52 and an nRF53 in the toolchain's tests |

A chip package reads `blocks/` as `bsp-arm:blocks` in its `[chip]` table.

## Licence

The hand-written drivers and runtimes are Apache-2.0.  The declarations of the two machines are generated from the
CMSDK and IoT Kit SVD files of Arm Limited's V2M-MPS2 board-support pack, whose `licenseText` element says the files can
be freely distributed and that modifications are clearly marked; `LICENSE` reproduces it, and the manifest names it
`LicenseRef-Arm-SVD`.
