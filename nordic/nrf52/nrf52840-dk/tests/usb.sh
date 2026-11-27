#!/bin/bash
# The nRF52840-DK's USB device: `hal.usb` on the chip's USBD, through
# the Nordic USBD driver in novo-lang (orbit/bsp/nordic/blocks/nrf_usbd.nv),
# which the board names with `@hal(usb)`.
#
#   bash tests/usb.sh                                   # builds only
#   NOVO_BENCH_DK=1366:1015:<serial> bash tests/usb.sh  # and the bench
#
# Without a board the suite checks the driver and the image:
#
#   1. the probe builds with `--cov`, and its hal.usb is the novo-lang
#      driver, with no C USB device in the image; the family runtime has
#      no C file and no `drivers` key; for the nRF52832-DK, which has no
#      USBD, the same program builds with hal.usb answering as absent
#      hardware;
#   2. the descriptors in the driver, byte for byte: the device's 18
#      bytes, the configuration's 39 with the length it declares, its
#      interface and three endpoints, and the strings' lengths.
#
# With NOVO_BENCH_DK naming the DK's J-Link, it flashes
# tests/usb_probe.nv and checks, over RTT:
#
#   3. what the device answers before it is enabled, and what the
#      bring-up wrote, read back: the USBD enabled, EVENTCAUSE.READY
#      cleared, the crystal running, errata 171's and 187's registers
#      back to their idle values;
#   4. with a cable in the DK's nRF USB connector (J3): the host
#      enumerates the device (1915:520F, "NovoBLE" "BLE HCI USB"),
#      btusb's first HCI commands arrive and each is answered, the
#      standard requests usb_host.py sends are answered and three
#      others stalled, a line written to endpoint 2 OUT comes back on
#      endpoint 2 IN, a packet the host does not read is given up after
#      one second and is not there when the host reads later, the
#      endpoints the device does not have are refused, and the device
#      leaves the bus when it detaches.  The
#      host's half needs write access to the device's usbfs node, which
#      the board's udev rules grant.  Without the cable there is no
#      VBUS: the device stays unconnected, which the suite checks, and
#      it says the host's rows need the cable;
#   5. every line of nrf_usbd.nv with a coverage hook ran, but for a line
#      a `cov: skip` marker excuses with its reason.  Without the cable
#      the suite lists the lines that need it and does not fail on them.
#
# One probe-rs runs at a time on the DK's probe: the bench section waits
# for any other to finish.  It resets the board when it is done.  When
# the probe prints nothing over RTT within 120 s of starting probe-rs,
# the suite fails there and reads no coverage: the board then still
# runs an earlier image.

set -uo pipefail

# The board this script flashes or reads is held for the whole run (tests/lib/bench_lock.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && git rev-parse --show-toplevel)/tests/lib/bench_lock.sh"
bench_lock NOVO_BENCH_DK

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
PROBE="$HERE/usb_probe.nv"
DRIVER="$(cd "$PKG/../../blocks" && pwd)/nrf_usbd.nv"
RUNTIME="$(cd "$PKG/../runtime" && pwd)"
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
echo "  bsp-nrf52840-dk — the USB device"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }
for tool in arm-none-eabi-nm arm-none-eabi-objdump python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    echo "  (skipped — $tool not installed)"
    finish
  fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_usb_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
ELF="$WORK/usb.elf"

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
rows=$(arm-none-eabi-objdump --dwarf=decodedline "$ELF" 2>/dev/null | awk '$1 == "nrf_usbd.nv"' | wc -l)
if grep -q "hal.usb on NrfUsbd (hal_usb)" "$WORK/build.log" && [ "$rows" -gt 0 ] \
   && ! grep -qE ' _usb_(poll|handle_ep0_setup|ep0_send|ep_tx_buf|config_descriptor)$' <<< "$(arm-none-eabi-nm "$ELF")"; then
  pass "the image's hal.usb is the USBD driver in novo-lang ($rows line-table rows in nrf_usbd.nv), with no C USB device"
else
  fail "the image's hal.usb is not the novo-lang driver" \
       "rows=$rows; $(grep "board's drivers" "$WORK/build.log")"
fi
if [ ! -e "$RUNTIME/hal_extern.c" ] && ! grep -qE '^ *drivers *=' "$RUNTIME/runtime.toml" \
   && [ -z "$(find "$RUNTIME" -name '*.c')" ]; then
  pass "the nRF52 family runtime has no C file and no drivers key"
else
  fail "the nRF52 family runtime still carries C" "$(ls "$RUNTIME"; grep -n drivers "$RUNTIME/runtime.toml")"
fi
mkdir -p "$WORK/n832"
if (cd "$WORK/n832" && "$NOVO" build --target=nrf52832-dk --memory-report=none \
      -o "$WORK/n832/usb.elf" "$PROBE") > "$WORK/n832.log" 2>&1 \
   && grep -qE "absent hardware answers for .*hal\.usb" "$WORK/n832.log"; then
  pass "for the nRF52832-DK, which has no USBD, hal.usb answers as absent hardware"
else
  fail "the nRF52832-DK's hal.usb is not absent hardware" \
       "$(grep -E "error|board's drivers" "$WORK/n832.log" | head -5)"
fi

# ── 2. the descriptors ─────────────────────────────────────────────────────
echo ""
echo "2. the descriptors"
desc=$(python3 - "$DRIVER" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
def lit(name):
    m = re.search(r'^let %s = "((?:[^"\\]|\\.)*)"' % name, src, re.M)
    s = m.group(1)
    return bytes(int(h, 16) if h else ord(c)
                 for h, c in re.findall(r'\\x([0-9A-Fa-f]{2})|(.)', s))
def num(name):
    return int(re.search(r'^let %s = (\d+)' % name, src, re.M).group(1))
d, c = lit("DEVICE_DESC"), lit("CONFIG_DESC")
lang, man, prod = lit("STRING_LANG"), lit("STRING_MANUFACTURER"), lit("STRING_PRODUCT")
ok = lambda b, w: print(("ok " if b else "bad ") + w)
ok(len(d) == 18 == d[0] == num("DEVICE_DESC_LEN") and d[1] == 1,
   "the device descriptor is 18 bytes, its own length")
ok(d[2:4] == b"\x00\x02" and d[4:7] == b"\xe0\x01\x01" and d[7] == 64,
   "USB 2.0, class E0/01/01, 64-byte packets on endpoint 0")
ok(d[8:12] == b"\x15\x19\x0f\x52" and d[14:18] == b"\x01\x02\x00\x01",
   "1915:520F, strings 1 and 2, no serial number, one configuration")
ok(len(c) == num("CONFIG_DESC_LEN") == c[2] | (c[3] << 8) == 39,
   "the configuration is 39 bytes, the total length it declares")
ok(c[0:2] == b"\x09\x02" and c[4] == 1 and c[5] == 1 and c[9:11] == b"\x09\x04" and c[13] == 3,
   "one interface, value 1, with three endpoints")
eps = [c[i:i + 7] for i in (18, 25, 32)]
ok([(e[0], e[1], e[2], e[3], e[4] | (e[5] << 8)) for e in eps]
   == [(7, 5, 0x81, 3, 64), (7, 5, 0x02, 2, 64), (7, 5, 0x82, 2, 64)],
   "endpoint 0x81 interrupt, 0x02 and 0x82 bulk, 64 bytes each")
ok(all(len(s) == s[0] == num(n) and s[1] == 3
       for s, n in ((lang, "STRING_LANG_LEN"), (man, "STRING_MANUFACTURER_LEN"),
                    (prod, "STRING_PRODUCT_LEN"))),
   "each string descriptor is its own length")
ok(man[2:].decode("utf-16-le") == "NovoBLE" and prod[2:].decode("utf-16-le") == "BLE HCI USB",
   "the strings read NovoBLE and BLE HCI USB")
PY
)
while IFS= read -r l; do
  case "$l" in
    "ok "*) pass "${l#ok }" ;;
    *) fail "${l#bad }" ;;
  esac
done <<< "$desc"

# ── 3. the bench ───────────────────────────────────────────────────────────
echo ""
echo "3. the device, on the DK"
if [ -z "${NOVO_BENCH_DK:-}" ]; then
  skip "NOVO_BENCH_DK is unset; set it to the DK's J-Link (1366:1015:<serial>) to run sections 3 to 5"
  finish
fi
if ! command -v probe-rs > /dev/null 2>&1; then
  fail "NOVO_BENCH_DK is set and probe-rs is not installed"
  finish
fi

LOG="$WORK/run.log"
clean() { sed -e 's/\[Terminal\] //g' -e 's/^[0-9:.]*: //' "$LOG"; }
while grep -qF -- "$NOVO_BENCH_DK" <<< "$(pgrep -a -x probe-rs)"; do sleep 1; done
timeout 180 probe-rs run --chip "$CHIP" --probe "$NOVO_BENCH_DK" "$ELF" > "$LOG" 2>&1 &
runner=$!
# probe-rs lists the machine's USB devices before it opens the probe,
# and that waits while the kernel enumerates a device on one of the
# hubs it reads: a device that fails its enumeration and retries holds
# probe-rs for as long as it does, tens of seconds, before anything is
# flashed.  The probe's own time starts at its first line.
started=""
for _ in $(seq 1 1200); do
  if grep -aq 'usb probe' "$LOG"; then started=1; break; fi
  kill -0 "$runner" 2> /dev/null || break
  sleep 0.1
done
if [ -z "$started" ]; then
  kill "$runner" 2> /dev/null
  wait "$runner" 2> /dev/null
  fail "the probe printed nothing over RTT within 120 s of starting probe-rs" \
       "$(tail -5 "$LOG")
probe-rs waits while the kernel enumerates a USB device; the kernel log says which:
$(journalctl -k --since '-3 min' 2> /dev/null | grep -E 'usb [0-9.-]+:' | tail -3)"
  # The board still runs the image an earlier run flashed, so its
  # coverage table is not this image's and is not read.
  finish
fi
host_out=""
host_rc=""
found=""
for _ in $(seq 1 550); do
  grep -aq 'probe done' "$LOG" && break
  # The host's half runs while the probe echoes.
  if [ -z "$host_rc" ] && grep -aq '^.*echo ready' "$LOG"; then
    # The kernel publishes the device's strings in sysfs a little after
    # it configures the device: look for up to three seconds.
    for _ in $(seq 1 30); do
      found=$(python3 "$HERE/usb_host.py" find)
      case "$found" in *"|"?*) break ;; esac
      sleep 0.1
    done
    host_out=$(python3 "$HERE/usb_host.py" exercise 2>&1)
    host_rc=$?
  fi
  sleep 0.1
done
kill "$runner" 2> /dev/null
wait "$runner" 2> /dev/null
out=$(clean)
expect() {
  if grep -qxF -- "$1" <<< "$out"; then pass "$2"
  else fail "$2: no line '$1'" "$(grep -av '^\s*$' <<< "$out" | tail -24)"; fi
}
value() { sed -n "s/^$1=\\(-\\?[0-9a-z]*\\)$/\\1/p" <<< "$out" | head -1; }
expect "configured before=0"  "before init the device is not configured"
expect "write before=0"       "a write is refused"
expect "read before=-1"       "a read finds nothing"
expect "hci before=-1"        "and no HCI command is queued"
expect "control=0"            "a control transfer from the device is refused: a device never starts one"
expect "driver write before=0" "and the driver itself refuses a write before the host configures the device"
expect "enable=1"             "attach enabled the USBD"
expect "eventcause ready=0"   "and cleared EVENTCAUSE.READY once the USBD was ready"
expect "hfxo=1"               "the crystal runs"
expect "errata 171 bit=0"     "erratum 171's register is back to idle"
expect "errata 187 reg=0"     "and erratum 187's"
vbus=$(value vbus)
rev=$(value revision)
[ -n "$rev" ] && pass "the chip is revision $rev, which errata 171, 187 and 199 apply to"

# ── 4. the host ────────────────────────────────────────────────────────────
echo ""
echo "4. the host, over the nRF USB connector"
if [ "$vbus" = "0" ]; then
  expect "pullup=0"           "without VBUS the D+ pull-up stays off"
  expect "configured=0"       "and the device stays unconfigured"
  expect "probe done"         "the probe runs to its end"
  skip "no cable in the DK's nRF USB connector (J3): VBUS is absent, so enumeration, the HCI commands, the requests and the echo were not run"
else
  expect "pullup=1"           "with VBUS the D+ pull-up is on"
  expect "configured=1"       "the host configured the device"
  ms=$(value "configured after ms")
  [ -n "$ms" ] && pass "in $ms ms from the pull-up"
  case "$found" in
    "found "*"NovoBLE|BLE HCI USB") pass "the host lists 1915:520F as NovoBLE, BLE HCI USB (bus and address ${found#found })" ;;
    *) fail "the host does not list the device as NovoBLE, BLE HCI USB" "$found" ;;
  esac
  first=$(sed -n 's/^hci cmd=//p' <<< "$out" | head -1)
  cmds=$(value "hci commands"); sent=$(value "events sent")
  if [ "$first" = "3075" ] && [ "${cmds:-0}" -ge 2 ] && [ "$sent" = "$cmds" ]; then
    pass "btusb's first command was HCI_Reset (0x0C03), and $cmds commands each got their event: the next came only after the host read the last"
  else
    fail "the HCI commands were not answered" "first=$first commands=$cmds events=$sent"
  fi
  while IFS= read -r l; do
    case "$l" in
      "ok "*) pass "host: ${l#ok }" ;;
      "") ;;
      *) fail "host: ${l#bad }" ;;
    esac
  done <<< "$host_out"
  [ "$host_rc" = "0" ] || fail "usb_host.py exercise exited $host_rc"
  echoed=$(value echoed)
  if [ "$echoed" = "14" ]; then
    pass "the probe read the 14-byte line on endpoint 2 OUT and sent it back on endpoint 2 IN"
  else
    fail "the echo did not happen" "echoed=$echoed"
  fi
  expect "write untaken=0"      "a packet the host does not read: the write gives up"
  ms=$(value "untaken after ms")
  if [ -n "$ms" ] && [ "$ms" -ge 1000 ] && [ "$ms" -lt 1100 ]; then
    pass "after its bound of one second ($ms ms by the board's clock)"
  else
    fail "the untaken write did not give up after one second" "untaken after ms=$ms"
  fi
  expect "host done=5"          "the host found no packet on endpoint 2 IN afterwards, and said so on endpoint 2 OUT"
  expect "write ep0=0"          "a write to endpoint 0 is refused"
  expect "write ep8=0"          "and to endpoint 8"
  expect "read ep0=-1"          "a read of endpoint 0 is refused"
  expect "read ep2=-1"          "endpoint 2 holds no packet once read"
  expect "pullup after detach=0" "detach drops the pull-up"
  expect "probe done"           "the probe runs to its end"
  sleep 1
  if [ "$(python3 "$HERE/usb_host.py" find)" = "none" ]; then
    pass "and the device leaves the host's bus"
  else
    fail "the device is still on the host's bus after detaching"
  fi
fi

# ── 5. coverage ────────────────────────────────────────────────────────────
echo ""
echo "5. line coverage of the USBD driver, on the board"
read -r addr size < <(arm-none-eabi-nm -S "$ELF" \
                        | awk '$4 == "novo_cov_bits" {print "0x" $1, $2}')
if probe-rs read --chip "$CHIP" --probe "$NOVO_BENCH_DK" b8 "$addr" "$((16#$size))" \
     -o "$WORK/table.bin" -f binary > "$WORK/read.log" 2>&1; then
  cov=$(python3 "$REPO/scripts/device_coverage.py" "$ELF" "$WORK/table.bin" \
          "$WORK/_novo/usb_probe_nrf52840-dk" "$DRIVER")
  rc=$?
  summary=$(grep ': covered' <<< "$cov" | sed -E 's|^.*/([^/]+): covered |\1 |')
  if [ "$rc" = "0" ]; then
    pass "every line of nrf_usbd.nv with a hook ran: $summary"
  elif [ "$vbus" = "0" ]; then
    skip "without the cable $summary; the lines that need the host: $(grep -c 'not run' <<< "$cov")"
  else
    fail "lines of nrf_usbd.nv that did not run" "$cov"
  fi
else
  fail "the coverage table could not be read" "$(tail -3 "$WORK/read.log")"
fi
probe-rs reset --chip "$CHIP" --probe "$NOVO_BENCH_DK" > /dev/null 2>&1 || true

finish
