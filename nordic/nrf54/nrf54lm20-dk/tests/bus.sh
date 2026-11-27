#!/bin/bash
# hal.i2c and hal.spi on the nRF54LM20 DK, through the nRF54L family's
# TWIM and SPIM drivers, orbit/bsp/nordic/blocks/nrf54_twim.nv and
# nrf54_spim.nv, which the chip's src/chip.nv names with `@hal(i2c)` and
# `@hal(spi)`.
#
#   bash tests/bus.sh                                       # the build only
#   NOVO_BENCH_NRF54=1366:1068:<serial> bash tests/bus.sh   # and the bench
#
# The program is tests/bus_probe.nv.  Nothing is wired to the board's
# I2C pins (P1.03 SDA, P1.04 SCL) or SPI pins (P1.07 SCK, P1.06 MOSI,
# P1.05 MISO), so the bench checks what an unattached bus shows, not a
# device: a chip on the bus is NOT part of this suite, and neither is a
# loopback from MOSI to MISO.  Without a board the script checks:
#
#   1. the probe builds for the DK; the image's hal.i2c and hal.spi are
#      the drivers', their line-table rows in nrf54_twim.nv and
#      nrf54_spim.nv; a program that does not use either bus holds none
#      of the code; the two buses name serial instances of different
#      numbers (TWIM22 and SPIM21), so neither switches the other.
#
# With NOVO_BENCH_NRF54 naming the DK's J-Link, it flashes the probe with
# `probe-rs download`, starts it with a pin reset and attaches to its RTT,
# and checks:
#
#   2. the TWIM: ENABLE, FREQUENCY at each rate, SCL and SDA idling high,
#      the NACK of every address from 8 to 119, the time of a scan at each
#      rate, each shape of transfer (write, read, write_read, the register
#      helpers, 255 and 256 bytes) answering a NACK, the bus answering
#      after them;
#   3. the SPIM: ENABLE, the divisor at each rate, SCK idling at each
#      mode's level, MISO read through its pull-up and pull-down, the byte
#      counts EasyDMA reports for transfers of every size, the time a write
#      takes at each rate, the modes that take anomaly 8's workaround, and
#      the TWIM and SPIM of instance 22 taking the shared ENABLE register
#      in turn;
#   4. the line coverage of the two drivers and of the I2cBus and SpiBus
#      bodies of embedded-hal-nv, read out of the DK's RAM.
#
# SPIM00, SPIM30 and the extra high drive of the 128 MHz instance are not
# on this board's pins and are NOT VERIFIED on a board: the probe runs the
# 128 MHz arithmetic on SPIM21.  The last image left on the board is blink.
# One probe-rs runs at a time on the DK's probe: the bench section waits for
# any other to finish, and holds /tmp/novo-lm20-<serial>.lock.  Needs the
# arm-none-eabi binutils and python3; the bench needs probe-rs and nrfutil.
# The compiler is $NOVO, or bin/novo in the repository this package sits
# in.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/bus_probe.nv"
BLINK="$REPO/examples/intro/blink.nv"
BLOCKS="$(cd "$PKG/../../blocks" && pwd)"
SOURCE="$(bash "$REPO/scripts/embedded_hal_source.sh" "$PKG")"
CHIP=nRF54LM20A
NRFUTIL="${NRFUTIL:-$HOME/.nrfutil/bin/nrfutil}"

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
echo "  bsp-nrf54lm20-dk — hal.i2c and hal.spi through the TWIM and SPIM drivers"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_lm20_bus_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/bus.elf"

# ── 1. the build ───────────────────────────────────────────────────────────
echo ""
echo "1. the build"
if (cd "$WORK" && "$NOVO" build --target=nrf54lm20-dk --cov --memory-report=none \
      -o "$ELF" "$PROBE") > "$WORK/build.log" 2>&1 && [ -f "$ELF" ]; then
  pass "the probe builds for nrf54lm20-dk"
else
  fail "the probe does not build" "$(tail -10 "$WORK/build.log")"
  finish
fi
if grep -qF "hal.i2c on Nrf54I2c (hal_i2c), hal.spi on Nrf54Spi (hal_spi)" "$WORK/build.log" \
   && ! grep -q "absent hardware answers for.*hal.i2c" "$WORK/build.log" \
   && ! grep -q "absent hardware answers for.*hal.spi" "$WORK/build.log"; then
  pass "hal.i2c and hal.spi call the drivers the chip's src/chip.nv names"
else
  fail "the board's drivers are not the ones its chip's src/chip.nv names" "$(grep "board's drivers" "$WORK/build.log")"
fi
rows_twim=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf54_twim.nv"' | wc -l)
rows_spim=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf54_spim.nv"' | wc -l)
if [ "$rows_twim" -gt 0 ] && [ "$rows_spim" -gt 0 ]; then
  pass "the image's buses are the drivers ($rows_twim line-table rows in nrf54_twim.nv, $rows_spim in nrf54_spim.nv)"
else
  fail "the image has no line-table rows for the drivers" "twim=$rows_twim spim=$rows_spim"
fi
out=$(cd "$WORK" && "$NOVO" build --target=nrf54lm20-dk "$BLINK" 2>&1); rc=$?
blink_rows=$(arm-none-eabi-objdump --dwarf=decodedline "$WORK/blink.elf" 2>/dev/null | awk '$1 == "nrf54_twim.nv" || $1 == "nrf54_spim.nv"' | wc -l)
blink_syms="$(arm-none-eabi-nm "$WORK/blink.elf" 2>/dev/null)"
if [ $rc -eq 0 ] && [ "$blink_rows" = 0 ] && ! grep -qE "Nrf54I2c|Nrf54Spi|TWIM54_|SPIM54_" <<< "$blink_syms"; then
  pass "a DK program that uses neither bus holds none of the drivers' code or buffers"
else
  fail "blink on the DK carries a bus driver (rc=$rc)" "rows=$blink_rows; $(grep -E 'Nrf54I2c|Nrf54Spi|TWIM54_|SPIM54_' <<< "$blink_syms")"
fi
# A serial instance is a TWIM, a SPIM, a UARTE and the rest at once: its
# number is the digits of its name.
t=$(sed -n 's/.*twim: Nrf54Twim.of(GLOBAL_TWIM\([0-9]*\)_S).*/\1/p' "$PKG/../chips/nrf54lm20a/src/chip.nv")
s=$(sed -n 's/.*spim: Nrf54Spim.of(GLOBAL_SPIM\([0-9]*\)_S).*/\1/p' "$PKG/../chips/nrf54lm20a/src/chip.nv")
if [ -n "$t" ] && [ -n "$s" ] && [ "$t" != "$s" ]; then
  pass "hal.i2c is TWIM$t and hal.spi is SPIM$s, instances of different numbers: a bus instance is I2C or SPI, not both"
else
  fail "hal.i2c (TWIM${t:-?}) and hal.spi (SPIM${s:-?}) are one instance, or the board names neither"
fi

# ── 2-4. the bench ─────────────────────────────────────────────────────────
echo ""
echo "2. the TWIM, on the bench"
if [ -z "${NOVO_BENCH_NRF54:-}" ]; then
  skip "NOVO_BENCH_NRF54 is unset; set it to the DK's J-Link (1366:1068:<serial>) to run sections 2 to 4"
  finish
fi
for tool in probe-rs "$NRFUTIL"; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    fail "NOVO_BENCH_NRF54 is set and $tool is not installed"
    finish
  fi
done
SERIAL="${NOVO_BENCH_NRF54##*:}"
exec 9> "/tmp/novo-lm20-$SERIAL.lock"
flock -w 900 9 || { fail "the bench lock /tmp/novo-lm20-$SERIAL.lock is held"; finish; }
wait_probe() {
  while grep -qF -- "$NOVO_BENCH_NRF54" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
}
# boot <elf>: flash the image, read it back, and start it with a pin reset.
# workaround(nrf54lm20-dk-core-faults-on-some-starts) --disable-double-buffering:
# probe-rs issue 3775, double-buffered writes through a J-Link leave one or
# two words of the image wrong on this chip.
boot() {
  local try
  for try in 1 2 3 4; do
    wait_probe
    if timeout 90 probe-rs download --verify --disable-double-buffering --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" "$1" > "$WORK/download.log" 2>&1 \
       && "$NRFUTIL" device reset --serial-number "$SERIAL" --reset-kind RESET_PIN > "$WORK/reset.log" 2>&1; then
      return 0
    fi
    sleep 2
  done
  return 1
}
LOST=0
for try in 1 2 3 4; do
  if boot "$ELF"; then
    wait_probe
    timeout 40 probe-rs attach --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" "$ELF" > "$WORK/rtt.log" 2>&1 &
    runner=$!
    for _ in $(seq 1 200); do
      grep -aq 'probe done' "$WORK/rtt.log" && break
      kill -0 "$runner" 2> /dev/null || break
      sleep 0.2
    done
    sleep 0.3
    kill "$runner" 2> /dev/null
    wait "$runner" 2> /dev/null
    grep -aq 'probe done' "$WORK/rtt.log" && break
  fi
  LOST=$((LOST + 1))
done
[ "$LOST" = 0 ] || echo "  ($LOST start(s) of the image printed nothing and were made again)"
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
  fail "the probe did not run to its end in four starts" "$(grep -av '^\s*$' "$WORK/rtt.log" | tail -12)"
  finish
fi
pass "the probe runs to its end"
expect "enable before init=0"                "TWIM22's ENABLE is 0 before the bus is started"
expect "nobody before init=0"                "a write before init starts the bus by itself, and nobody answers"
expect "enable after the first write=6"      "which enables TWIM22 (ENABLE 6)"
expect "frequency at 100k=26738688"          "init(100000) writes FREQUENCY K100 (0x01980000)"
expect "frequency at 250k=67108864"          "init(250000) writes K250 (0x04000000)"
expect "frequency at 400k=104857600"         "init(400000) writes K400 (0x06400000)"
expect "frequency at 1M=267386880"           "init(1000000) writes K1000 (0x0FF00000)"
expect "frequency at 0=26738688"             "init(0) writes K100"
expect "twim pure 100k=26738688"             "the rate table: 100 kHz is K100"
expect "twim pure below 100k=26738688"       "50 kHz is K100"
expect "twim pure 300k=67108864"             "300 kHz is K250"
expect "twim pure 500k=104857600"            "500 kHz is K400"
expect "twim pure 2M=267386880"              "2 MHz is K1000"
expect "scl idle=1"                          "SCL idles high through the chip's pull-up"
expect "sda idle=1"                          "SDA idles high through the chip's pull-up"
expect "scan acks=0"                         "no address from 8 to 119 answers at 100 kHz: each is a NACK"
expect "scan acks at 400k=0"                 "nor at 400 kHz"
expect "scan acks after the nacks=0"         "nor after every shape of transfer to a missing device"
expect "scl idle after=1"                    "SCL idles high after the NACKs"
expect "sda idle after=1"                    "and SDA"
t100=$(val "scan us at 100k"); t250=$(val "scan us at 250k"); t400=$(val "scan us at 400k"); t1000=$(val "scan us at 1M")
if [ -n "$t100" ] && [ -n "$t250" ] && [ -n "$t400" ] && [ -n "$t1000" ] \
   && [ "$t100" -gt "$t250" ] && [ "$t250" -gt "$t400" ] && [ "$t400" -gt "$t1000" ]; then
  pass "a scan of 112 addresses takes $t100 us at 100 kHz, $t250 us at 250 kHz, $t400 us at 400 kHz and $t1000 us at 1 MHz: each rate is faster than the last"
else
  fail "the scan times do not fall with the rate" "100k=${t100:-} 250k=${t250:-} 400k=${t400:-} 1M=${t1000:-}"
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
expect "spim21 enable before init=0"         "SPIM21's ENABLE is 0 before the bus is started"
expect "transfer before init=255"            "a transfer before init starts the bus by itself and reads MISO's pull-up"
expect "spim21 enable after the first transfer=7" "which enables SPIM21 (ENABLE 7)"
expect "spim21 divisor at start=16"          "at 1 MHz (PRESCALER 16 of the 16 MHz core clock)"
expect "sck idle in mode 0=0"                "SCK idles low in mode 0"
expect "miso with pull-up=1"                 "MISO reads high through its pull-up"
expect "transfer 0xA5 on an idle bus=255"    "transfer(0xA5) on a bus no device drives answers 0xFF"
expect "transfer 0 on an idle bus=255"       "and transfer(0)"
expect "transfer amounts=101"                "EasyDMA moved one byte each way (DMA.TX.AMOUNT 1, DMA.RX.AMOUNT 1)"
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
expect "write 10 amounts=10000"              "a write of 10 bytes moves 10 and receives none (DMA.TX.AMOUNT 10, DMA.RX.AMOUNT 0)"
expect "write 255 txd=255"                   "a write of 255 bytes is one transaction of 255"
expect "write 600 last txd=90"               "a write of 600 bytes ends with a transaction of 90 (255, 255, 90)"
expect "write 0 amounts kept=90"             "a write of nothing starts no transaction"
expect "sck idle in mode 1=0"                "SCK idles low in mode 1"
expect "sck idle in mode 2=1"                "high in mode 2"
expect "sck idle in mode 3=1"                "and high in mode 3"
expect "anomaly 8 transfer=255"              "a transfer in mode 0 at a divisor of 16 runs through anomaly 8's workaround and completes"
expect "divisor 2 transfer=255"              "and at a divisor of 2, which needs none"
band "write 100 us at 125k" 6300 7200        "a write of 100 bytes at 125 kHz, the slowest divisor (126), 6300 us of clocks"
band "write 100 us at 1M" 800 1300           "at 1 MHz (800 us of clocks)"
band "write 100 us at 8M" 100 500            "at 8 MHz (100 us of clocks)"
band "write 100 us above 8M" 100 500         "a request for 32 MHz runs at 8 MHz"
expect "divisor at 125k=126"                 "PRESCALER 126 at 125 kHz, the slowest the instance has"
expect "divisor at 1M=16"                    "16 at 1 MHz"
expect "divisor at 8M=2"                     "2 at 8 MHz"
expect "divisor above 8M=2"                  "2 for a request above 8 MHz"
expect "divisor at 0=126"                    "126 for a rate of 0"
expect "pure 16M/1M=16"                      "the divisor table: 1 MHz from 16 MHz is 16"
expect "pure 16M/3M=6"                       "3 MHz is 6, the even divisor at or above 5.33"
expect "pure 16M/9M=2"                       "9 MHz is 2, the lowest"
expect "pure 16M/1k=126"                     "1 kHz is 126, the highest"
expect "pure 128M/64M=4"                     "64 MHz from 128 MHz is 4, the lowest of that instance"
expect "pure 128M/16M=8"                     "16 MHz from 128 MHz is 8"
expect "identity enable as spim=7"           "SPIM22 started: the instance's ENABLE is 7"
expect "identity spim22 transfer=255"        "and SPIM22 transfers"
expect "identity i2c write=0"                "a hal.i2c write starts TWIM22 by itself and meets a NACK"
expect "identity enable as twim=6"           "the instance's ENABLE is 6: TWIM22 took it from SPIM22"
expect "identity enable as spim again=7"     "SPIM22 started again takes it back"
expect "identity i2c read=-1"                "and TWIM22 takes it again on the next read"
expect "identity enable as twim again=6"     "(ENABLE 6)"
expect "identity enable after a spi write=7" "a write on SPIM22 takes it back"
expect "fast instance divisor=16"            "a SPIM told its core clock is 128 MHz takes a divisor of 16 for 8 MHz"
expect "fast instance transfer=255"          "and transfers with the extra high drive on its pins"

echo ""
echo "4. line coverage of the drivers, on the board"
read -r addr size < <(arm-none-eabi-nm -S "$ELF" | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
tried=0; ok=0
for tried in 1 2 3 4; do
  wait_probe
  if timeout 30 probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_NRF54" b8 "$addr" "$((16#$size))" \
       -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then ok=1; break; fi
  sleep 2
done
if [ "$ok" = 1 ]; then
  stem="$WORK/_novo/bus_probe_nrf54lm20-dk"
  # embedded-hal-nv's I2cBus and SpiBus: each trait from its line to the
  # first following line that is not indented, a blank line or a comment.
  ranges=()
  for tr in I2cBus SpiBus; do
    lo=$(grep -n "^pub trait $tr\$" "$SOURCE" | head -1 | cut -d: -f1)
    hi=$(awk -v lo="$lo" 'NR > lo && /^[^ \t\/]/ { print NR - 1; exit }' "$SOURCE")
    ranges+=("$SOURCE:$lo-$hi")
  done
  if cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" "$stem" \
             "$BLOCKS/nrf54_twim.nv" "$BLOCKS/nrf54_spim.nv" "${ranges[@]}"); then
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
if (cd "$WORK" && "$NOVO" build --target=nrf54lm20-dk "$BLINK") > "$WORK/blink.log" 2>&1 && boot "$WORK/blink.elf"; then
  pass "blink is on the board and the board is reset"
else
  fail "blink did not flash" "$(tail -4 "$WORK/download.log" 2> /dev/null)"
fi
finish
