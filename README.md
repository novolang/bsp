# Board support packages of novo-lang

The chip packages, reference boards and vendor support packages that the
[novo-lang](https://novo-lang.org) toolchain builds device programs with.  Each package is published in the
[registry](https://novo-lang.org/packages); this repository is the source of those packages.

## A program for a board

A project names the chip package of its board, and the build takes the support packages through it:

```toml
# novo.toml
[dependencies]
bsp-chip-nrf52840 = "^0.1.0"
```

```sh
novo build --target=nrf52840-dk src/main.nv
```

`--target` names a reference board of the chip package, or a board the project keeps under `boards/<name>/`.
The [board table](https://novo-lang.org/docs/embedded/boards.html) lists the boards and what each has shown on its hardware, and the [board package page](https://novo-lang.org/docs/embedded/bsp.html) describes chips, boards, pins and drivers.

## The packages

| Package | Directory | Holds |
|---|---|---|
| `bsp-arm` | `arm/` | The blocks several vendors share (the Cortex-M core peripherals) and the emulated MPS2 machines |
| `bsp-nordic` | `nordic/` | The drivers and start-up code of the nRF51, nRF52, nRF53 and nRF54 families |
| `bsp-chip-nrf51822` | `nordic/nrf51/chips/nrf51822/` | The chip, and the board `pca10001` |
| `bsp-chip-nrf52832` | `nordic/nrf52/chips/nrf52832/` | The chip, and the board `nrf52832-dk` |
| `bsp-chip-nrf52840` | `nordic/nrf52/chips/nrf52840/` | The chip, and the board `nrf52840-dk` |
| `bsp-chip-nrf5340` | `nordic/nrf53/chips/nrf5340/` | The chip, and the board `nrf5340-dk` |
| `bsp-chip-nrf54l15` | `nordic/nrf54/chips/nrf54l15/` | The chip, and the board `nrf54l15-dk` |
| `bsp-chip-nrf54lm20a` | `nordic/nrf54/chips/nrf54lm20a/` | The chip, and the board `nrf54lm20-dk` |

A chip package holds `src/chip.nv`, the declaration of the chip's peripherals, interrupt lines and memory map,
and its reference boards under `boards/<slug>/`.  A support package holds what the chips of one vendor share.
The README of each package describes it in full.

## Layout

```
arm/                         bsp-arm
nordic/                      bsp-nordic
  blocks/                    the drivers the families share
  nrf52/
    chips/nrf52840/          bsp-chip-nrf52840
      src/chip.nv
      boards/nrf52840-dk/    a reference board of the chip
```

## Licences

The packages are licensed under Apache-2.0.  A chip's `src/chip.nv` is generated from the vendor's CMSIS-SVD
file and carries that file's licence beside it: the Nordic files are BSD-3-Clause, and the Arm files are
distributed under Arm's terms for its SVD files.  Each package's `LICENSE` and README name the holder and the
terms.

## Contributing

This repository is a mirror: the packages are developed in the novo-lang repository and copied here at each
publish.  A problem with a board or a chip is reported on the [bug tracker](https://novo-lang.org/bugs).
