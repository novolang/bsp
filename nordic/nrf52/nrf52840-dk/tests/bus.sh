#!/bin/bash
# hal.i2c and hal.spi on the nRF52840-DK, through the nRF52 family's TWIM
# and SPIM drivers, orbit/bsp/nordic/blocks/nrf_twim.nv and nrf_spim.nv,
# which the chip's src/chip.nv names with `@hal(i2c)` and `@hal(spi)`.
#
#   bash tests/bus.sh                                   # the build only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/bus.sh  # and the bench
#
# The program is tests/bus_probe.nv.  Nothing is wired to the board's
# I2C pins (P0.26 SDA, P0.27 SCL) or SPI pins (P1.15 SCK, P1.14 MISO,
# P1.13 MOSI), so the bench checks what an unattached bus shows, not a
# device: a chip on the bus is NOT part of this suite, and neither is a
# loopback from MOSI to MISO.  Without a board the script checks:
#
#   1. the probe builds for the DK; the image's hal.i2c and hal.spi are
#      the drivers', their line-table rows in nrf_twim.nv and nrf_spim.nv;
#      a program that does not use either bus holds none of the code; the
#      two buses name instances of different identities (TWIM0 is 3 and
#      SPIM2 is 35), so neither switches the other.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes the probe with
# probe-rs, which streams RTT, and checks:
#
#   2. the TWIM: ENABLE, FREQUENCY at each rate, SCL and SDA idling high,
#      the NACK of every address from 8 to 119, the time of a scan at each
#      rate, each shape of transfer (write, read, write_read, the register
#      helpers, 255 and 256 bytes) answering a NACK, the bus answering
#      after them;
#   3. the SPIM: ENABLE, FREQUENCY at each rate, SCK idling at each mode's
#      level, MISO read through its pull-up and pull-down, the byte counts
#      EasyDMA reports for transfers of every size, the time a write takes
#      at each rate, SPIM3 at 8, 16 and 32 MHz, and the TWIM and SPIM of
#      identity 3 taking the shared ENABLE register in turn;
#   4. the line coverage of the two drivers and of the I2cBus and SpiBus
#      bodies of embedded-hal-nv, read out of the DK's RAM.
#
# The last image left on the board is blink.  One probe-rs runs at a time
# on the DK's probe: the bench section waits for any other to finish, and
# holds /tmp/novo-dk-<serial>.lock.  Needs the arm-none-eabi binutils and
# python3; the bench needs probe-rs.  The compiler is $NOVO, or bin/novo
# in the repository this package sits in.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
CHIP_NV="$PKG/../chips/nrf52840/src/chip.nv"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/bus_probe.nv"
BLINK="$REPO/examples/intro/blink.nv"
BLOCKS="$(cd "$PKG/../../blocks" && pwd)"
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"
CHIP=nRF52840_xxAA

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }
skip() { echo "  - $1"; }
finish() {
  echo "══════════════════════════════════════════"
  echo "  pass=$PASS fail=$FAIL"
  echo "══════════════════════════════════════════"
  [ "$FAIL" = "0" ]
  exit $?
}

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-nrf52840-dk — hal.i2c and hal.spi through the TWIM and SPIM drivers"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_bus_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/bus.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk --cov --memory-report=none \
      -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 && [ -f "$ELF" ]; then
  pass "the probe builds for nrf52840-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if grep -qF "hal.i2c on NrfI2c (hal_i2c), hal.spi on NrfSpi (hal_spi)" "$WORK/build.log" \
   && ! grep -q "absent hardware answers for.*hal.i2c" "$WORK/build.log" \
   && ! grep -q "absent hardware answers for.*hal.spi" "$WORK/build.log"; then
  pass "hal.i2c and hal.spi call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
rows_twim=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_twim.nv"' | wc -l)
rows_spim=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_spim.nv"' | wc -l)
if [ "$rows_twim" -gt 0 ] && [ "$rows_spim" -gt 0 ]; then
  pass "the image's buses are the drivers ($rows_twim line-table rows in nrf_twim.nv, $rows_spim in nrf_spim.nv)"
else
  fail "the image has no line-table rows for the drivers" "twim=$rows_twim spim=$rows_spim"
fi
out=$(cd "$WORK" && "$NOVO" build --target=nrf52840-dk "$BLINK" 2>&1); rc=$?
blink_rows=$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/blink.elf" 2>/dev/null | awk '$1 == "nrf_twim.nv" || $1 == "nrf_spim.nv"' | wc -l)
blink_syms="$(arm-none-eabi-nm "$WORK/blink.elf" 2>/dev/null)"
if [ $rc -eq 0 ] && [ "$blink_rows" = 0 ] && ! grep -qE "NrfI2c|NrfSpi|TWIM_TX|SPIM_TX" <<< "$blink_syms"; then
  pass "a DK program that uses neither bus holds none of the drivers' code or buffers"
else
  fail "blink on the DK carries a bus driver (rc=$rc)" "rows=$blink_rows; $(grep -E 'NrfI2c|NrfSpi|TWIM_|SPIM_' <<< "$blink_syms")"
fi
# The identity of a TWIM or SPIM is its interrupt line: TWIM0 and SPIM0 are
# 3, TWIM1 and SPIM1 are 4, SPIM2 is 35 and SPIM3 is 47.
ident() {
  case "$1" in TWIM0|SPIM0) echo 3 ;; TWIM1|SPIM1) echo 4 ;; SPIM2) echo 35 ;; SPIM3) echo 47 ;; *) echo "?$1" ;; esac
}
t=$(sed -n 's/.*twim: NrfTwim.of(\([A-Z0-9]*\)).*/\1/p' "$CHIP_NV")
s=$(sed -n 's/.*spim: NrfSpim.of(\([A-Z0-9]*\)).*/\1/p' "$CHIP_NV")
if [ -n "$t" ] && [ -n "$s" ] && [ "$(ident "$t")" != "$(ident "$s")" ]; then
  pass "hal.i2c is $t (identity $(ident "$t")) and hal.spi is $s (identity $(ident "$s")): a bus instance is I2C or SPI, not both"
else
  fail "hal.i2c ($t) and hal.spi ($s) share an identity, or the board names neither"
fi

# ── 2-4. the bench ─────────────────────────────────────────────────────────
echo ""
echo "2. the TWIM, on the bench"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1015:<serial>) to run sections 2 to 4"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi
SERIAL="${NOVO_BENCH_DK##*:}"
exec 9> "/tmp/novo-dk-$SERIAL.lock"
flock -w 600 9 || { fail "the bench lock /tmp/novo-dk-$SERIAL.lock is held"; finish; }
wait_probe() {
  while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
wait_probe
timeout 90 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" > "$WORK/rtt.log" 2>&1 &
runner=$!
for _ in $(seq 1 400); do
  grep -aq 'probe done' "$WORK/rtt.log" && break
  kill -0 "$runner" 2> /dev/null || break
  sleep 0.2
done
sleep 0.3
# The coverage table is read while the image runs, after it is done.
kill "$runner" 2> /dev/null
wait "$runner" 2> /dev/null
out=$(sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$WORK/rtt.log" | tr -d '\r')
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' "$WORK/rtt.log" | tail -12)"; fi
}
val() { sed -n "s/^$1=\\(-\\{0,1\\}[0-9]*\\)\$/\\1/p" <<< "$out" | head -1; }
band() {
  # band <label> <lo> <hi> <text>
  local got; got=$(val "$1")
  if [ -n "$got" ] && [ "$got" -ge "$2" ] && [ "$got" -le "$3" ]; then pass "$4: $got, within $2 to $3"
  else fail "$4: ${got:-no line} is not within $2 to $3"; fi
}
if ! grep -qx "probe done" <<< "$out"; then
  fail "the probe did not run to its end" "$(grep -av '^\s*$' "$WORK/rtt.log" | tail -12)"
  finish
fi
pass "the probe runs to its end"
expect "enable before init=0"                "TWIM0's ENABLE is 0 before the bus is started"
expect "nobody before init=0"                "a write before init starts the bus by itself, and nobody answers"
expect "enable after the first write=6"      "which enables TWIM0 (ENABLE 6)"
expect "frequency at 100k=26738688"          "init(100000) writes FREQUENCY K100 (0x01980000)"
expect "frequency at 250k=67108864"          "init(250000) writes K250 (0x04000000)"
expect "frequency at 400k=104857600"         "init(400000) writes K400 (0x06400000)"
expect "frequency at 1M=104857600"           "init(1000000) writes K400, the fastest the TWIM has"
expect "frequency at 0=26738688"             "init(0) writes K100"
expect "twim pure 100k=26738688"             "the rate table: 100 kHz is K100"
expect "twim pure below 100k=26738688"       "50 kHz is K100"
expect "twim pure 300k=67108864"             "300 kHz is K250"
expect "twim pure 500k=104857600"            "500 kHz is K400"
expect "scl idle=1"                          "SCL idles high through the chip's pull-up"
expect "sda idle=1"                          "SDA idles high through the chip's pull-up"
expect "scan acks=0"                         "no address from 8 to 119 answers at 100 kHz: each is a NACK"
expect "scan acks at 400k=0"                 "nor at 400 kHz"
expect "scan acks after the nacks=0"         "nor after every shape of transfer to a missing device"
expect "scl idle after=1"                    "SCL idles high after the NACKs"
expect "sda idle after=1"                    "and SDA"
t100=$(val "scan us at 100k"); t250=$(val "scan us at 250k"); t400=$(val "scan us at 400k")
if [ -n "$t100" ] && [ -n "$t250" ] && [ -n "$t400" ] && [ "$t100" -gt "$t250" ] && [ "$t250" -gt "$t400" ]; then
  pass "a scan of 112 addresses takes $t100 us at 100 kHz, $t250 us at 250 kHz and $t400 us at 400 kHz: each rate is faster than the last"
else
  fail "the scan times do not fall with the rate" "100k=${t100:-} 250k=${t250:-} 400k=${t400:-}"
fi
# A NACK costs START, address, W, NACK and STOP, about ten bit times at
# the bus rate and a fixed part in the driver and the chip; the 100 kHz
# scan is 60 to 140 us an address slower than the 400 kHz one (ten bit
# times differ by 75 us).
if [ -n "$t100" ] && [ -n "$t400" ]; then
  per=$(( (t100 - t400) / 112 ))
  if [ "$per" -ge 60 ] && [ "$per" -le 140 ]; then
    pass "an address is $per us slower at 100 kHz than at 400 kHz, the ten or so bit times the clocks differ by"
  else
    fail "an address is $per us slower at 100 kHz than at 400 kHz, not 60 to 140"
  fi
fi
expect "nobody write=0"                      "write to a missing device answers false"
expect "nobody read=-1"                      "read answers None"
expect "nobody write_read=-1"                "write_read answers None"
expect "nobody write_read empty=-1"          "write_read with nothing to send answers None"
expect "nobody read_reg=-1"                  "read_reg answers None"
expect "nobody write_reg=0"                  "write_reg answers false"
expect "nobody read 0 bytes=-1"              "a read of 0 bytes (taken as 1) answers None"
expect "nobody read 300 bytes=-1"            "a read of 300 bytes (taken as 255) answers None"
expect "write of 256 bytes=0"                "a write of 256 bytes is refused"
expect "write of 255 bytes=0"                "a write of 255 bytes goes out and meets a NACK"
expect "write_read of 256 bytes=-1"          "a write_read of 256 bytes is refused"
expect "write_read of 255 bytes=-1"          "a write_read of 255 bytes goes out and meets a NACK"
expect "hal read_reg=-1"                     "hal.i2c.read_reg answers -1 for a device that does not acknowledge"
expect "hal write_reg=0"                     "hal.i2c.write_reg answers false"

echo ""
echo "3. the SPIM, on the bench"
expect "spim2 enable before init=0"          "SPIM2's ENABLE is 0 before the bus is started"
expect "transfer before init=255"            "a transfer before init starts the bus by itself and reads MISO's pull-up"
expect "spim2 enable after the first transfer=7" "which enables SPIM2 (ENABLE 7)"
expect "spim2 frequency at start=268435456"  "at 1 MHz (FREQUENCY M1, 0x10000000)"
expect "sck idle in mode 0=0"                "SCK idles low in mode 0"
expect "miso with pull-up=1"                 "MISO reads high through its pull-up"
expect "transfer 0xA5 on an idle bus=255"    "transfer(0xA5) on a bus no device drives answers 0xFF"
expect "transfer 0 on an idle bus=255"       "and transfer(0)"
expect "transfer amounts=101"                "EasyDMA moved one byte each way (TXD.AMOUNT 1, RXD.AMOUNT 1)"
expect "read 4 sum=1020"                     "read(4) answers four bytes of 0xFF"
expect "read 0 length=0"                     "read(0) answers none"
expect "read negative length=0"              "read(-3) answers none"
expect "read 300 length=300"                 "read(300) answers 300 bytes, in two transactions"
expect "read 300 sum=76500"                  "all of them 0xFF"
expect "read 600 length=600"                 "read(600) answers 600 bytes, in three transactions"
expect "miso with pull-down=0"               "MISO reads low once its pad is pulled down"
expect "read 4 sum with pull-down=0"         "read(4) answers four bytes of 0"
expect "transfer 0xFF with pull-down=0"      "transfer(0xFF) answers 0"
expect "transfer 0x00 with pull-up again=255" "and 0xFF again with the pull-up back"
expect "write 10 amounts=10000"              "a write of 10 bytes moves 10 and receives none (TXD.AMOUNT 10, RXD.AMOUNT 0)"
expect "write 255 txd=255"                   "a write of 255 bytes is one transaction of 255"
expect "write 600 last txd=90"               "a write of 600 bytes ends with a transaction of 90 (255, 255, 90)"
expect "write 0 amounts kept=90"             "a write of nothing starts no transaction"
expect "sck idle in mode 1=0"                "SCK idles low in mode 1"
expect "sck idle in mode 2=1"                "high in mode 2"
expect "sck idle in mode 3=1"                "and high in mode 3"
band "write 100 us at 125k" 6300 7200        "a write of 100 bytes at 125 kHz (6400 us of clocks)"
band "write 100 us at 1M" 800 1300           "at 1 MHz (800 us of clocks)"
band "write 100 us at 8M" 100 500            "at 8 MHz (100 us of clocks)"
band "write 100 us above 8M on SPIM2" 100 500 "a request for 32 MHz on SPIM2 runs at 8 MHz"
expect "frequency 125k=33554432"             "FREQUENCY K125 (0x02000000) at 125 kHz"
expect "frequency 1M=268435456"              "M1 (0x10000000) at 1 MHz"
expect "frequency 8M=2147483648"             "M8 (0x80000000) at 8 MHz"
expect "frequency above 8M on SPIM2=2147483648" "M8 for a request above 8 MHz on SPIM2"
expect "frequency at 0=33554432"             "K125, the slowest, for a rate of 0"
expect "pure 500k=134217728"                 "the rate table: 500 kHz is K500"
expect "pure 250k=67108864"                  "250 kHz is K250"
expect "pure 2M=536870912"                   "2 MHz is M2"
expect "pure 4M=1073741824"                  "4 MHz is M4"
expect "pure 16M fast=167772160"             "16 MHz on SPIM3 is M16 (0x0A000000)"
expect "pure 32M fast=335544320"             "32 MHz on SPIM3 is M32 (0x14000000)"
expect "pure 20M slow=2147483648"            "20 MHz on SPIM0 to SPIM2 is M8"
expect "blocks of 0 bytes=0"                 "anomaly 198's RAM blocks: none for an empty buffer"
expect "blocks low=1"                        "block 0 for a buffer inside it"
expect "blocks across=3"                     "blocks 0 and 1 for a buffer across their boundary"
expect "blocks high=256"                     "bit 8 for a buffer from 0x20010000 up"
expect "blocks at the top=256"               "and for the last block"
expect "spim3 enable before init=0"          "SPIM3's ENABLE is 0 before init"
expect "spim3 enable=7"                      "init enables SPIM3 (ENABLE 7)"
expect "spim3 frequency at 8M=2147483648"    "M8 at 8 MHz on SPIM3"
expect "spim3 transfer=255"                  "SPIM3 transfers one byte against MISO's pull-up"
expect "spim3 read 100 sum=25500"            "and reads 100 bytes of 0xFF"
expect "spim3 write 100 txd=100"             "and writes 100 in one transaction"
expect "spim3 frequency at 16M=167772160"    "M16 at 16 MHz on SPIM3"
expect "spim3 transfer at 16M=255"           "a transfer at 16 MHz"
expect "spim3 frequency at 32M=335544320"    "M32 at 32 MHz on SPIM3"
expect "spim3 read at 32M sum=2040"          "a read of 8 bytes at 32 MHz in mode 3"
expect "spim3 rxd amount=8"                  "EasyDMA moved all 8"
expect "anomaly 198 register after=511"      "anomaly 198's register holds the value it had before the transfers, 0x1FF"
expect "identity enable as spim=7"           "SPIM0 started: the identity's ENABLE is 7"
expect "identity spim0 transfer=255"         "and SPIM0 transfers"
expect "identity i2c write=0"                "a hal.i2c write starts TWIM0 by itself and meets a NACK"
expect "identity enable as twim=6"           "the identity's ENABLE is 6: TWIM0 took it from SPIM0"
expect "identity enable as spim again=7"     "SPIM0 started again takes it back"
expect "identity i2c read=-1"                "and TWIM0 takes it again on the next read"
expect "identity enable as twim again=6"     "(ENABLE 6)"
expect "identity enable after a spi write=7" "a write on SPIM0 takes it back"

echo ""
echo "4. line coverage of the drivers, on the board"
read -r addr size < <(arm-none-eabi-nm -S "$ELF" | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  stem="$WORK/_novo/bus_probe_nrf52840-dk"
  # embedded-hal-nv's I2cBus and SpiBus: each trait from its line to the
  # first following line that is not indented, a blank line or a comment.
  ranges=()
  for tr in I2cBus SpiBus; do
    lo=$(grep -n "^pub trait $tr\$" "$SOURCE" | head -1 | cut -d: -f1)
    hi=$(awk -v lo="$lo" 'NR > lo && /^[^ \t\/]/ { print NR - 1; exit }' "$SOURCE")
    ranges+=("$SOURCE:$lo-$hi")
  done
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" "$stem" \
             "$BLOCKS/nrf_twim.nv" "$BLOCKS/nrf_spim.nv" "${ranges[@]}"); then
    pass "every line with a hook ran: $(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |' | paste -sd ',' | sed 's/,/, /g')"
  else
    fail "lines that did not run" "$cov"
  fi
else
  fail "the coverage table could not be read" "$(tail -3 "$WORK/read.log")"
fi

# ── the last image ─────────────────────────────────────────────────────────
echo ""
echo "5. blink, flashed last"
wait_probe
if (cd "$WORK" && "$NOVO" build --target=nrf52840-dk "$BLINK") > "$WORK/blink.log" 2>&1 \
   && timeout 60 probe-rs download --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$WORK/blink.elf" > "$WORK/dl.log" 2>&1 \
   && timeout 30 probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1; then
  pass "blink is on the board and the board is reset"
else
  fail "blink did not flash" "$(tail -4 "$WORK/dl.log" 2> /dev/null)"
fi
finish
