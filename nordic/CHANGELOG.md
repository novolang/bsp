# Changelog

Every published version, newest first.  This file is on the publish allow-list, so it travels with the package.

## 0.1.0 — 2026-11-27

The first release.  The drivers of the nRF51 to nRF54 families (`blocks/`, `nrf52/blocks/`, `nrf54/blocks/`), the family
runtimes (`nrf51/runtime/` to `nrf54/runtime/`) and the micro:bit machine (`nrf51/microbit/`), which the novo-lang
repository's catalogue held as the directory `orbit/bsp/nordic/`.  The chip packages `bsp-chip-nrf51822`,
`bsp-chip-nrf52832`, `bsp-chip-nrf52840`, `bsp-chip-nrf5340`, `bsp-chip-nrf54l15` and `bsp-chip-nrf54lm20a` read the
directories as `bsp-nordic:<path>`.  A build of a chip of the catalogue reads the same files from the checkout or the
toolchain, and a board of the catalogue builds the image it built before the packages existed.
