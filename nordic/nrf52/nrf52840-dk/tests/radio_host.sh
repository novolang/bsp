#!/bin/bash
# The nRF52840's radio backend and random number generator on the host: radio_nrf52.nv and rng_nrf52.nv, tested over
# registers the runtime keeps as cells.
#
#   bash tests/radio_host.sh
#
# The tests are in the two modules.  A write to a task register changes nothing on the host and a test sets the events and the
# captures the backend reads, so the suite checks the logic the Link Layer depends on: the tables of ramp-ups and chain delays by PHY
# and coding, the transmit power levels, the shortcuts of the turn-around, the packet layout each PHY writes (and erratum 191's
# register), the clock's 64-bit extension and the time an access address's capture stands for, the waits and their bounds, the turn-around
# measurement, and the generator's holds and pool.  It checks:
#
#   1. the tests of the modules pass;
#   2. every function ran, and every branch of the modules was taken;
#   3. every line of the modules ran but the lines of a function marked `cov: skip`: the two functions that copy a PDU
#      through `pdu_mem`, which reads a `Vec`'s octets through a 32-bit address that a 64-bit host does not map; the bench run of orbit/ble/autopts/controller/ll_nrf52_run.sh runs them.
#
# The modules the backend uses are copied into a directory of their own, as `tests/qspi_host.sh` does.  Needs no board.  The
# compiler is $NOVO, or bin/novo in the repository this package sits in.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
BLOCKS="$PKG/../blocks"
SHARED="$PKG/../../blocks"
RADIO_SRC="$REPO/orbit/noble-radio/src"

PASS=0; FAIL=0
pass() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
fail() { echo "  ✗ $1"; [ -n "${2:-}" ] && printf '%s\n' "$2" | sed 's/^/    /'; FAIL=$((FAIL + 1)); }
finish() {
  echo "══════════════════════════════════════════"
  echo "  pass=$PASS fail=$FAIL"
  echo "══════════════════════════════════════════"
  [ "$FAIL" = "0" ]
  exit $?
}

echo ""
echo "══════════════════════════════════════════"
echo "  bsp-nrf52840-dk — the radio backend and the generator, on the host"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_radio_host_XXXXXX")
trap 'rm -rf "$WORK"' EXIT
cp "$RADIO_SRC"/*.nv "$SHARED/pdu_mem.nv" "$BLOCKS/nrf52_radio.nv" "$BLOCKS/radio_nrf52.nv" "$BLOCKS/rng_nrf52.nv" "$WORK/"

# A `cov: skip` comment sits above a function; the lines it covers are the function's, to the next line that is not indented deeper than the
# function's own header.  Prints `F<name>` for the function and `<line>` for each of its lines.
skipped_lines() {
  awk '
    /cov: skip/ { want = 1; next }
    want && /^[ ]*fn / { match($0, /^[ ]*/); base = RLENGTH; name = $0; sub(/^[ ]*fn /, "", name); sub(/[(<].*/, "", name); print "F" name; print NR; want = 2; next }
    want == 2 { match($0, /^[ ]*/); if (RLENGTH > base || $0 ~ /^[ ]*$/) { print NR } else { want = 0 } }
  ' "$1"
}

check_module() {
  local dir="$1" mod="$2" out rc tests skipped funs left f n
  echo ""
  echo "$mod"
  out=$(cd "$dir" && "$NOVO" test --cov "$mod.nv" 2>&1); rc=$?
  tests=$(command grep -cE '^  ✓' <<< "$out")
  if [ "$rc" -eq 0 ] && ! command grep -qE '^  ✗|DIED' <<< "$out"; then
    pass "$mod.nv: the $tests tests pass"
  else
    fail "$mod.nv tests" "$(tail -8 <<< "$out")"
    return
  fi
  skipped=" $(skipped_lines "$dir/$mod.nv" | tr '\n' ' ') "
  # The functions that did not run, the branches that were not taken and the lines that did not run, less those of a function marked `cov: skip`.
  funs=$(awk '/^  Uncovered:/ { on = 1; next } on && /^    - / { print $2 }' <<< "$out")
  left=""
  for f in $funs; do
    case "$skipped" in *" F$f "*) ;; *) left="$left $f" ;; esac
  done
  if [ -z "$left" ]; then
    pass "$mod.nv: every function ran but the ones marked cov: skip ($(command grep -E '^  Coverage:' <<< "$out" | sed -E 's/.*: ([0-9]+\/[0-9]+).*/\1/'))"
  else
    fail "$mod.nv: a function did not run" "functions:$left"
  fi
  left=""
  for n in $(command grep -E '^  Branches not taken:' <<< "$out" | sed 's/^  Branches not taken: //' | tr ' ' '\n' | sed 's/:.*//' | sort -un); do
    case "$skipped" in *" $n "*) ;; *) left="$left $n" ;; esac
  done
  if [ -z "$left" ]; then
    pass "$mod.nv: every branch was taken but the ones of the functions marked cov: skip ($(command grep -E '^  Branches:' <<< "$out" | sed -E 's/.*: ([0-9]+\/[0-9]+).*/\1/'))"
  else
    fail "$mod.nv: a branch was not taken" "lines:$left"
  fi
  left=""
  for n in $(command grep -E '^  Lines uncovered:' <<< "$out" | sed 's/.*://'); do
    case "$skipped" in *" $n "*) ;; *) left="$left $n" ;; esac
  done
  if [ -z "$left" ]; then
    pass "$mod.nv: every line ran but the lines of the functions marked cov: skip"
  else
    fail "$mod.nv: lines that no test ran" "lines:$left"
  fi
}

for mod in radio_nrf52 rng_nrf52; do
  check_module "$WORK" "$mod"
done

finish
