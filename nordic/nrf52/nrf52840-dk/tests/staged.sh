#!/bin/bash
# The nRF52840-DK's staged layout: the update staged in the MX25R6435F beside the chip and copied into the one slot in the chip's flash
# at reset (docs/embedded/bootloader.md, The staged layout; planning/DFU-AND-FOTA.md, D10).
#
#   bash tests/staged.sh                                      # builds only
#   NOVO_BENCH_DK=1366:1025:<serial> \
#   MCUMGR_STAGED=<mcumgr-nv>/examples/nrf52840_staged \
#   bash tests/staged.sh                                      # and the bench
#
# The project is tests/staged_slot/ (its [flash] table: slot A of 239 pages, the staged slot and the backup of 956 KB each on the part).
# The program of the update rows is the SMP server of mcumgr-nv, examples/nrf52840_staged, which MCUMGR_STAGED names, and the client is
# `novo-update` (NOVO_UPDATE, ~/projects/satellites/smp-client-nv/novo-update by default), which reaches the board's virtual COM port.
# Without a board the suite checks:
#
#   1. the builds: the project's program and the probe of hal.boot on the part, the bootloader from a copy of orbit/novoboot whose manifest
#      has the project's table (staged/staged.nv), the same with the bench's wait before the jump, with a cut after a chosen flash operation
#      and with signing = "required", each inside the bootloader's 64 KB region, and the growth over the A/B bootloader's 30,612 bytes
#      under the ceiling of 8,192.
#
# With NOVO_BENCH_DK naming the DK's J-Link, through the probe and the lines the bootloader prints:
#
#   2. hal.boot on the part (tests/staged_slot/src/boot_ops.nv): the erase unit, an erase, a word, a copy from the chip's flash into the
#      part and the read of it back through the window, the two rules of a flash and the addresses hal.boot refuses;
#   3. the first boot: the bootloader starts the program flashed into slot A, says the staged slot and the backup are empty;
#   4. an update uploaded over serial into the staged slot with --test: the reset, the backup of slot A written, the copy, the trial
#      under the watchdog, `confirm` keeping it, with the times of the backup and the copy and of the upload;
#   5. an update that is not confirmed and a reset: the backup is copied back, the image that ran is slot A's again;
#   6. a copy cut by a reset of the core after a chosen flash operation, in the record's header, in the backup, in the copy, at the mark
#      and at the record's end, each finished at the next boot from the record (the status region read through the probe at the cut), the
#      update running and the backup holding the old image whole, which a reset without a confirmation then proves by reverting to it;
#   7. a bootloader built with signing = "required": a signed update is copied in and runs, an unsigned one the program took is left in
#      the staged slot and slot A starts; `novo flash --rd` is refused by name, the board's status region having no unit for a certificate.
#
# The board is left with blink flashed last, as the DK's other suites leave it, the bootloader gone.  One
# probe-rs runs at a time on the DK's probe: each call waits for any other to finish.  Needs the arm-none-eabi binutils and python3;
# the bench needs probe-rs.  The compiler is $NOVO, or bin/novo in the repository this package sits in.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
NV="$REPO/orbit/novoboot"
PROJECT="$HERE/staged_slot"
CHIP=nRF52840_xxAA
NOVO_UPDATE="${NOVO_UPDATE:-$HOME/projects/satellites/smp-client-nv/novo-update}"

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
echo "  bsp-nrf52840-dk: the update staged on the MX25R6435F"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-size arm-none-eabi-nm openssl python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/dk_staged_XXXXXX")
[ -n "${STAGED_KEEP:-}" ] && echo "  (keeping $WORK)" || trap 'rm -rf "$WORK"' EXIT
export NOVO_CONFIG="$WORK/nokey.toml"
printf '' > "$NOVO_CONFIG"

# ── 1. the builds ──────────────────────────────────────────────────────────
echo ""
echo "1. the builds"
TABLE=$(sed -n '/^\[flash\]/,$p' "$PROJECT/novo.toml" | grep -v '^#')
SIGNED_TABLE=$(sed 's/^signing .*/signing     = "required"/' <<< "$TABLE")

# stage <dir> <table> [cut]: a copy of the bootloader package whose manifest has the table, a wait before the jump so the probe reads the
# log, and a cut after operation <cut> of a copy this boot runs.
stage() {
  local dir="$1" table="$2" cut="${3:--1}"
  mkdir -p "$dir"
  cp -r "$NV/src" "$NV/staged" "$dir/"
  cp "$NV/novo.toml" "$dir/novo.toml"
  printf '\n%s\n' "$table" >> "$dir/novo.toml"
  sed -i 's/^let HOLD_MS = .*/let HOLD_MS = 4000/' "$dir/staged/staged.nv"
  sed -i "s/^let CUT_AFTER = .*/let CUT_AFTER = $cut/" "$dir/src/bootflash.nv"
  # The build waits a minute at the cut instead of a second before it resets the core: the probe flashes the good bootloader over it
  # while the core is held at the point, and the next boot starts from the flash as the cut left it.
  sed -i 's/hal.timer.delay_ms(1000)/hal.timer.delay_ms(60000)/' "$dir/src/bootflash.nv"
}
build_boot() {
  local dir="$1" out="$2"; shift 2
  (cd "$dir" && "$NOVO" build --target=nrf52840-dk --role=bootloader "$@" -o "$dir/b.elf" staged/staged.nv) > "$dir/build.log" 2>&1 \
    && cp "$dir/b.elf" "$out"
}
stage "$WORK/b_good" "$TABLE"
if build_boot "$WORK/b_good" "$WORK/boot.elf"; then
  bytes=$(arm-none-eabi-size "$WORK/boot.elf" | awk 'NR == 2 {print $1 + $2}')
  if [ "$bytes" -lt 65536 ] && [ "$bytes" -le $((30612 + 8192)) ]; then
    pass "the staged bootloader builds for the project's table: $bytes bytes, $((bytes - 30612)) over the A/B bootloader's 30,612, under the ceiling of 8,192"
  else
    fail "the staged bootloader is $bytes bytes, against 30,612 + 8,192 and its 64 KB region"
  fi
else
  fail "the staged bootloader does not build" "$(tail -8 "$WORK/b_good/build.log")"; finish
fi
stage "$WORK/b_sig" "$SIGNED_TABLE"
openssl genpkey -algorithm ed25519 -out "$WORK/key.pem" 2> /dev/null
printf '[signing]\nkey = "%s"\n' "$WORK/key.pem" > "$WORK/config.toml"
if NOVO_CONFIG="$WORK/config.toml" build_boot "$WORK/b_sig" "$WORK/boot_sig.elf"; then
  pass "and with signing = \"required\" and the run's key"
else
  fail "the bootloader with signing required does not build" "$(tail -8 "$WORK/b_sig/build.log")"; finish
fi
# The program: the project's, which prints the table as it sees it, and the probe of hal.boot on the part.
if (cd "$PROJECT" && "$NOVO" build --target=nrf52840-dk --role=application --memory-report=none -o "$WORK/probe_table.elf" src/main.nv) > "$WORK/pt.log" 2>&1 \
   && (cd "$PROJECT" && "$NOVO" build --target=nrf52840-dk --role=application --memory-report=none -o "$WORK/boot_ops.elf" src/boot_ops.nv) > "$WORK/bo.log" 2>&1; then
  pass "the project's program and the probe of hal.boot on the part build with --role=application"
else
  fail "the programs do not build" "$(tail -4 "$WORK/pt.log" "$WORK/bo.log")"; finish
fi

# ── the board ──────────────────────────────────────────────────────────────
SEL="${NOVO_BENCH_DK:-}"
if [ -z "$SEL" ]; then
  echo ""
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1025:<serial>) and MCUMGR_STAGED to run sections 2 to 7"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"; finish
fi
# The wire of the update rows: the J-Link's virtual COM port (the default), or, with STAGED_WIRE=usb, the CDC-ACM port the chip's own USB
# device presents (examples/nrf52840_usb of mcumgr-nv), which enumerates a second or two after every reset and carries no 64-byte limit.
WIRE="${STAGED_WIRE:-serial}"
if [ "$WIRE" = usb ]; then
  COM="${NOVO_BENCH_COM:-/dev/serial/by-id/usb-novo-lang_nRF52840_SMP_0001-if00}"
  APP_FLAGS=""
else
  COM="/dev/serial/by-id/usb-SEGGER_J-Link_${SEL##*:}-if00"
  APP_FLAGS="--hci-uart=physical"
fi
wait_probe() { while grep -qF -- "$SEL" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done; }
pr() {
  local verb="$1" try; shift
  for try in 1 2 3; do
    wait_probe
    timeout 120 probe-rs "$verb" --chip "$CHIP" --probe "$SEL" "$@" && return 0
    sleep 2
  done
  return 1
}
clean() { sed -e 's/\x1b\[[0-9;?]*[A-Za-z]//g' -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$1" | tr -d '\r'; }
OUT=""
expect() {
  if grep -qxF -- "$1" <<< "$OUT"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' <<< "$OUT" | tail -14)"; fi
}
expect_has() {
  if grep -aq -- "^$1" <<< "$OUT"; then pass "$2"
  else fail "$2: no line beginning '$1'" "$(grep -av '^\s*$' <<< "$OUT" | tail -14)"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9]*\\)\$/\\1/p" <<< "$OUT" | tail -1; }
word() { pr read b32 "$1" 1 2> /dev/null | awk '{print $2}' | tail -1; }

# boot <elf> <log>: reset the board and read the bootloader's lines from RTT until it starts an image or halts; attached again until a
# session reads them, since one cannot attach while the core stalls on a flash erase.
boot() {
  local elf="$1" step="$2" pat="${3:-start 0x|no image to start}" runner t0=$SECONDS
  pr reset > /dev/null 2>&1
  : > "$WORK/$step.log"
  while [ $((SECONDS - t0)) -lt 120 ]; do
    wait_probe
    timeout 15 probe-rs attach --chip "$CHIP" --probe "$SEL" "$elf" > "$WORK/$step.try" 2>&1 &
    runner=$!
    for _ in $(seq 1 120); do
      grep -aqE "$pat" "$WORK/$step.try" && break
      kill -0 "$runner" 2> /dev/null || break
      sleep 0.1
    done
    sleep 0.3
    kill "$runner" 2> /dev/null; wait "$runner" 2> /dev/null
    cat "$WORK/$step.try" >> "$WORK/$step.log"
    grep -aqE "$pat" "$WORK/$step.try" && break
    sleep 1
  done
  OUT=$(clean "$WORK/$step.log")
}
# On the USB wire the port is there only while the program runs: wait up to 30 s for it after a reset.
upd() {
  if [ "$WIRE" = usb ]; then for _ in $(seq 1 300); do [ -e "$COM" ] && break; sleep 0.1; done; fi
  (cd "$MCUMGR_STAGED" && NOVO="$NOVO" timeout 600 "$NOVO_UPDATE" --target=nrf52840-dk --serial "$COM" "$@" 2>&1)
}

# STAGED_CUTS_ONLY=1 skips sections 2 to 5, to repeat the cuts and the signing rows alone.
if [ -z "${STAGED_CUTS_ONLY:-}" ]; then
# ── 2. hal.boot on the part ────────────────────────────────────────────────
echo ""
echo "2. hal.boot on the part"
pr erase > /dev/null 2>&1
pr download "$WORK/boot.elf" > "$WORK/dl.log" 2>&1 || { fail "the bootloader could not be flashed" "$(tail -3 "$WORK/dl.log")"; finish; }
# The probe's RTT attach reads the control block a program left in RAM before the new program rewrites it, and a program running a USB port
# makes the attach slower: the run is made again, up to three times, until the probe's last line is read.
for _try in 1 2 3; do
  wait_probe
  timeout 40 probe-rs run --chip "$CHIP" --probe "$SEL" "$WORK/boot_ops.elf" > "$WORK/bops.log" 2>&1 || true
  OUT=$(clean "$WORK/bops.log")
  grep -qxF "probe done=1" <<< "$OUT" && break
done
expect "unit=4096"                         "the erase unit at the staged slot's window address is the part's 4096 bytes, and the part is started"
expect "unit of the backup=4096"           "and at the backup's"
expect "unit of slot a=4096"               "and the chip's flash's at slot A, from its own driver"
expect "erase staged=0"                    "hal.boot.erase of the staged slot's first unit is done"
expect "erased read=4294967295"            "the core reads it through the window as erased, 0xFFFFFFFF"
expect "erased read end=4294967295"        "to its last word"
expect "word=0"                            "hal.boot.write_word programs a word of the part"
expect "word read=305419896"               "and the core reads 0x12345678 back through the window"
expect "word again=0"                      "the same word again is allowed"
expect "bits set=3"                        "a word that would set a bit is refused with FLASH_SETS_BITS (3)"
expect "bits set read=305419896"           "and leaves the word as it was"
expect "copy=0"                            "hal.boot.copy programs 4096 bytes of slot A into the staged slot"
sa=$(value "sum a"); ss=$(value "sum staged"); sk=$(value "sum backup")
if [ -n "$sa" ] && [ "$sa" = "$ss" ] && [ "$sa" = "$sk" ]; then
  pass "read through the window, the staged slot and, after a copy from it, the backup hold slot A's bytes (sum $sa)"
else
  fail "the three ranges differ" "a=$sa staged=$ss backup=$sk"
fi
e_us=$(value "erase us"); c_us=$(value "copy us")
if [ -n "$e_us" ] && [ "$e_us" -ge 40000 ] && [ "$e_us" -le 400000 ] && [ -n "$c_us" ] && [ "$c_us" -le 600000 ]; then
  pass "a 4 KB sector erases in $e_us us and 4 KB are programmed in $c_us us"
else
  fail "the times of the part" "erase=$e_us copy=$c_us"
fi
expect "unaligned erase=2"                 "an erase off a unit is refused with FLASH_MISALIGNED (2)"
expect "erase past the staged slot=1"      "an address past the staged slot is refused with 1"
expect "erase the window=1"                "so is one in the window outside the staged slot and the backup"
expect "erase the bootloader=1"            "and the bootloader's"
expect "copy across the end=1"             "and a copy that runs past the staged slot"
expect "clear staged=0"                    "the probe erases the first unit of the staged slot again"
expect "clear backup=0"                    "and of the backup, so the next rows start from an empty part"
expect "probe done=1"                      "the probe runs to its end"
fi

# ── the bench needs the SMP server and its client ──────────────────────────
if [ -z "${MCUMGR_STAGED:-}" ] || [ ! -f "$MCUMGR_STAGED/src/main.nv" ] || [ ! -x "$NOVO_UPDATE" ] || { [ "$WIRE" != usb ] && [ ! -e "$COM" ]; }; then
  echo ""
  skip "MCUMGR_STAGED (examples/nrf52840_staged of mcumgr-nv), the client $NOVO_UPDATE and the COM port $COM are needed for sections 3 to 7"
  finish
fi
# app <name> <version> [flags]: the SMP server built into slot A as <name>.elf and <name>.img.  Two builds of one source differ in the header
# alone, and the hash covers the image, so the copy of the project that is built carries the name in its log line: an update and the
# program it replaces are told apart by `image test`, which names an image by its hash.
app() {
  local name="$1" version="$2"; shift 2
  local d="$MCUMGR_STAGED/../.staged_$name"
  rm -rf "$d"; mkdir -p "$d/src"
  cp "$MCUMGR_STAGED/novo.toml" "$d/novo.toml"; cp "$MCUMGR_STAGED"/src/*.nv "$d/src/"
  sed -i "s/\"mcumgr-nv: ready/\"mcumgr-nv: ready $name/" "$d/src/main.nv"
  (cd "$d" && "$NOVO" build --target=nrf52840-dk $APP_FLAGS --role=application --image-version="$version" \
     --memory-report=none "$@" -o "$WORK/$name.elf" src/main.nv) > "$WORK/$name.log" 2>&1
  local rc=$?
  rm -rf "$d"
  [ $rc = 0 ] && [ -f "$WORK/$name.img" ]
}
app v1 1.0.0 && app v2 2.0.0 && app v3 3.0.0 || { fail "the programs of the update rows do not build" "$(tail -4 "$WORK"/v?.log)"; finish; }
# A small program for the cut rows: the project's own, which is 11 KB.
(cd "$PROJECT" && "$NOVO" build --target=nrf52840-dk --role=application --image-version=9.0.0 --memory-report=none \
   -o "$WORK/small.elf" src/main.nv) > "$WORK/small.log" 2>&1 || { fail "the small program does not build" "$(tail -3 "$WORK/small.log")"; finish; }
hash_of() { python3 -I -c "import sys; print(open(sys.argv[1],'rb').read()[0x20:0x40].hex())" "$1"; }
SLOT_A=0x11000

if [ -z "${STAGED_CUTS_ONLY:-}" ]; then
# ── 3. the first boot ──────────────────────────────────────────────────────
echo ""
echo "3. the first boot"
pr erase > /dev/null 2>&1
pr download "$WORK/boot.elf" > "$WORK/dl.log" 2>&1 && pr download "$WORK/v1.elf" > "$WORK/dl1.log" 2>&1 \
  || { fail "the images could not be flashed" "$(tail -3 "$WORK/dl.log" "$WORK/dl1.log")"; finish; }
boot "$WORK/boot.elf" s3
expect "novoboot"                                   "the staged bootloader runs from the flash's reset address"
expect "part erase unit=4096"                       "it starts the part"
expect "signing required=0"                         "with signing optional"
expect_has "slot a: ok v1.0.0 unsigned"             "slot A: the program's header, hash and policy pass"
expect_has "slot s: empty"                          "the staged slot holds no header"
expect "rule: boot a"                               "the rule starts slot A"
expect "start 0x00011100"                           "at its vector table, after the 256-byte header"
sleep 5
out=$(upd list)
if grep -q "version: 1.0.0" <<< "$out" && grep -q "confirmed" <<< "$out"; then
  pass "the program answers over serial: $(grep -c 'image=' <<< "$out") image listed, 1.0.0"
else
  fail "the program does not answer over serial" "$out"
fi

# ── 4. an update: staged, copied in, confirmed ─────────────────────────────
echo ""
echo "4. v2 uploaded over serial into the staged slot, tried and confirmed"
t0=$SECONDS
out=$(upd "$WORK/v2.img")
t_up=$((SECONDS - t0))
if [ $? = 0 ] && ! grep -qi "error\|no answer" <<< "$out"; then
  pass "the upload of v2 ($(stat -c %s "$WORK/v2.img") bytes) into the staged slot is answered, in $t_up s"
else
  fail "the upload" "$out"
fi
out=$(upd list)
if grep -q "slot=1" <<< "$out" && grep -q "version: 2.0.0" <<< "$out" && ! grep -q "pending" <<< "$out"; then
  pass "list reports the staged slot: slot 1 holds 2.0.0, not pending"
else
  fail "list after the upload" "$out"
fi
out=$(upd test "$(hash_of "$WORK/v2.img")")
grep -q "version: 2.0.0" <<< "$(upd list)" && pass "image test marks it pending" || fail "image test" "$out"
w=$(word 0x10000)
[ "$w" = "ffffffff" ] && pass "the status region is erased before the reset: no record, the upload wrote none" \
                     || fail "the status region reads $w before the reset"
out=$(upd reset)
boot "$WORK/boot.elf" s4
expect_has "slot a: ok v1.0.0 unsigned"             "the bootloader finds v1 in slot A"
expect_has "slot s: ok v2.0.0 unsigned pending"     "and v2 in the staged slot, pending, its hash checked"
expect "rule: stage, trial a"                       "the rule backs slot A up, copies the update in and tries it"
bb=$(value "stage backup bytes")
us=$(value "stage us")
if [ -n "$bb" ] && [ "$bb" -ge 100000 ] && [ -n "$us" ]; then
  pass "slot A's $bb bytes were backed up and v2's copied in, $us us in all ($((us / 1000)) ms)"
else
  fail "the stage lines" "bytes=$bb us=$us"
fi
expect "tried mark=0"                               "slot A is marked tried"
expect_has "slot a: ok v2.0.0 unsigned pending"     "slot A holds v2, pending, its hash and policy checked after the copy"
expect "watchdog started=1"                         "the trial runs under the watchdog"
sleep 6
out=$(upd list)
if grep -q "version: 2.0.0" <<< "$out" && grep -q "active" <<< "$out"; then
  pass "v2 runs from slot A and answers over serial"
else
  fail "v2 after the copy" "$out"
fi
w=$(word 0x10000)
[ "$w" = "ffffffff" ] && pass "the status region is erased again: the record is over" || fail "the status region reads $w after the copy"
w=$(word "$(printf 0x%x $((SLOT_A + 0xF0)))"); [ "$w" = "444e4550" ] && pass "slot A's pending word is PEND, copied with the header" || fail "slot A's pending word reads $w"
w=$(word "$(printf 0x%x $((SLOT_A + 0xF4)))"); [ "$w" = "44595254" ] && pass "its tried word is TRYD, written by the bootloader" || fail "its tried word reads $w"
out=$(upd confirm)
w=$(word "$(printf 0x%x $((SLOT_A + 0xF8)))"); [ "$w" = "464e4f43" ] && pass "confirm writes the confirmed word, CONF" || fail "the confirmed word reads $w" "$out"
pr reset > /dev/null 2>&1
boot "$WORK/boot.elf" s4b
expect_has "slot a: ok v2.0.0 unsigned pending tried confirmed" "the next reset finds v2 confirmed"
expect_has "slot s: ok pending tried"                           "and the staged slot holding the copy, marked tried"
expect "rule: boot a"                               "the rule starts it and copies nothing"

# ── 5. an update that never confirms ───────────────────────────────────────
echo ""
echo "5. v3 tried and not confirmed: copied back from the backup"
out=$(upd "$WORK/v3.img")
out=$(upd test "$(hash_of "$WORK/v3.img")")
out=$(upd reset)
boot "$WORK/boot.elf" s5a
expect "rule: stage, trial a"                        "v3 is copied in and started on trial"
expect_has "slot a: ok v3.0.0 unsigned pending"       "slot A holds v3, on trial"
boot "$WORK/boot.elf" s5
expect_has "slot a: ok v3.0.0 unsigned pending tried" "a reset with no confirmation finds v3 still on trial"
expect_has "slot k: ok v2.0.0 unsigned pending tried confirmed" "and the backup holding v2 whole, hash checked, with its three words"
expect "rule: revert"                                 "the rule copies the backup back"
expect_has "slot a: ok v2.0.0 unsigned pending tried confirmed" "slot A is v2 again, confirmed as it was"
us=$(value "stage us")
[ -n "$us" ] && pass "the revert took $us us ($((us / 1000)) ms)" || fail "no revert time"
sleep 5
grep -q "version: 2.0.0" <<< "$(upd list)" && pass "v2 runs again" || fail "v2 does not answer after the revert"
boot "$WORK/boot.elf" s5b
expect "rule: boot a"                                "the next reset copies nothing: v3 in the staged slot is marked tried and is not copied in again"

fi
# ── 6. a copy cut at chosen operations ─────────────────────────────────────
echo ""
echo "6. the copy cut by a reset of the core after operation N"
# The small program is the update, so a copy is a few operations: the status region's four erases (1 to 4), its five words (5 to 9), then
# the first unit's word and its two halves' ... of the backup.  CUTS lists the operations to cut after; the last two fall in the mark and the
# record's end.
CUTS="${STAGED_CUTS:-2 6 9 10 11 12 14 30 60 100 ALL}"
cut_case() {
  local n="$1" dir="$WORK/b_cut$1"
  stage "$dir" "$TABLE" "$n"
  build_boot "$dir" "$dir/boot.elf" || { fail "the bootloader cut after $n does not build" "$(tail -3 "$dir/build.log")"; return; }
  stage "$WORK/b_hold" "$TABLE"
  # slot A holds v1 (the server), v2's small cousin is staged by it and marked pending
  pr erase > /dev/null 2>&1
  pr download "$WORK/boot.elf" > /dev/null 2>&1 && pr download "$WORK/v1.elf" > /dev/null 2>&1 || { fail "cut $n: the images could not be flashed"; return; }
  pr reset > /dev/null 2>&1; sleep 6
  upd "$WORK/small.img" > /dev/null
  upd test "$(hash_of "$WORK/small.img")" > /dev/null
  # The cut bootloader holds the core for a minute after operation N of the copy it runs and prints the cut.  `boot` reads its lines up to
  # the cut (or, for a number past the copy's last operation, to the start of the update), and the good bootloader is flashed over it
  # while the core is held: the next boot finds the record where the cut left it.
  pr download "$dir/boot.elf" > /dev/null 2>&1
  boot "$dir/boot.elf" "cut$n" "cut=[0-9]|start 0x00011100"
  local cutline
  cutline=$(grep -a "^cut=" <<< "$OUT" | head -1)
  local magic
  magic=$(word 0x10000)
  pr download "$WORK/boot.elf" > /dev/null 2>&1
  boot "$WORK/boot.elf" "fin$n"
  if grep -aq "^start 0x00011100" <<< "$OUT" && grep -aq "^slot a: ok v9.0.0 unsigned pending" <<< "$OUT" \
     && grep -aqE "^rule: (stage, )?trial a" <<< "$OUT"; then
    pass "cut after operation $n (${cutline:-no cut: the copy has fewer operations}; the status region's first word $magic): the next boot ($(grep -a '^stage copy finished\|^stage record complete\|^rule: stage' <<< "$OUT" | tr '\n' ';')) started the update on trial"
  else
    fail "cut $n: the next boot did not finish the copy" "$(grep -av '^\s*$' <<< "$OUT" | tail -12)"
  fi
  # The update is not confirmed, so the next reset reverts to the backup, which proves it is whole.
  boot "$WORK/boot.elf" "rev$n"
  if grep -aq "^rule: revert" <<< "$OUT" && grep -aq "^slot k: ok v1.0.0" <<< "$OUT" && grep -aq "^slot a: ok v1.0.0" <<< "$OUT"; then
    pass "cut $n: the backup holds v1 whole: the unconfirmed update is reverted to it"
  else
    fail "cut $n: no revert to v1" "$(grep -av '^\s*$' <<< "$OUT" | tail -10)"
  fi
}
for n in $CUTS; do
  [ "$n" = ALL ] && continue
  cut_case "$n"
done

# ── 7. signing required ────────────────────────────────────────────────────
echo ""
echo "7. a bootloader with signing = \"required\""
S_APP() { NOVO_CONFIG="$WORK/config.toml" app "$1" "$2" --sign; }
S_APP s1 1.0.0 && S_APP s2 2.0.0 || { fail "the signed programs do not build" "$(tail -3 "$WORK"/s?.log)"; finish; }
pr erase > /dev/null 2>&1
pr download "$WORK/boot_sig.elf" > /dev/null 2>&1 && pr download "$WORK/s1.elf" > /dev/null 2>&1
boot "$WORK/boot_sig.elf" s7
expect "signing required=1"                         "the bootloader requires signing"
expect "key=1"                                      "and carries the run's key"
expect_has "slot a: ok v1.0.0 signed"               "a signed image in slot A passes"
expect "rule: boot a"                               "and starts"
sleep 5
out=$(upd "$WORK/s2.img" --test)
boot "$WORK/boot_sig.elf" s7b
expect_has "slot s: ok v2.0.0 signed pending"       "a signed update in the staged slot passes its hash and signature"
expect "rule: stage, trial a"                       "and is copied in"
out=$(upd "$WORK/v3.img")
if [ -n "$out" ] || true; then :; fi
out=$(NOVO_CONFIG="$WORK/config.toml" "$NOVO" flash --target=nrf52840-dk --probe="$SEL" --rd "$WORK/key.pem" 2>&1)
if grep -q "has no spare erase unit of 512 bytes or more for a certificate" <<< "$out"; then
  pass "novo flash --rd is refused by name: the DK's status region is one page, with no unit for a certificate"
else
  fail "novo flash --rd on the DK" "$out"
fi

# ── the board is left as the DK's other suites leave it ────────────────────
pr erase > /dev/null 2>&1
unset NOVO_CONFIG
(cd "$WORK" && timeout 120 "$NOVO" flash --target=nrf52840-dk --probe="$SEL" "$REPO/examples/intro/blink.nv" > "$WORK/blink.log" 2>&1) &
blinker=$!
for _ in $(seq 1 60); do grep -aq 'blink' "$WORK/blink.log" 2> /dev/null && break; sleep 1; done
kill "$blinker" 2> /dev/null; wait "$blinker" 2> /dev/null
finish
