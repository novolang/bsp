#!/bin/bash
# The MPS2 AN505's watchdog under QEMU: the SSE-200's secure CMSDK APB
# watchdog at 0x50081000, through its driver, orbit/bsp/arm/blocks/cmsdk_watchdog.nv,
# which the board names with `@hal(watchdog)`.
#
#   bash tests/watchdog.sh
#
# The checks are tests/embedded/watchdog_bench.sh's, run under
# qemu-system-arm.  The watchdog counts the machine's 20 MHz board
# clock, which QEMU keeps exactly; its first expiry raises the core's
# NMI, whose default handler waits, so a program that stops feeding
# stops at half the timeout and the machine resets at the timeout.  The
# machine records no reset reason, so the runtime answers other (0)
# after every reset, and the probe, seeing no watchdog reset, starves
# the watchdog again on each boot: the second boot is seen by its
# banner, and the suite saves the coverage table once that boot has run
# its checks.

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SLUG=mps2-an505
QEMU_MACHINE=mps2-an505
DRIVER="$(cd "$HERE/../../../blocks" && pwd)/cmsdk_watchdog.nv"
DRIVER_TYPE=CmsdkWatchdog
FIRST_REASON=0
WATCHDOG_REASON=0
TIMEOUT_READ=1000
TOL_PCT=0
CAN_STOP=1
START_SAME=1
START_OTHER=1
NMI_HALF=1

source "$HERE/../../../../../../tests/embedded/watchdog_bench.sh"
