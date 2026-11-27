#!/bin/bash
# The rules of the external flash on the host: nor_mx25r.nv, the rules of
# the MX25R6435F that the QSPI driver (orbit/bsp/nordic/blocks/nrf_qspi_nor.nv)
# runs over its bus, tested over a simulated part.
#
#   bash tests/qspi_host.sh
#
# The simulated part (tests/nor_mx25r_tests.nv) is a bus, the trait the
# driver implements: a window of the part's first 64 KB that erases in 4 KB
# sectors, programs a page at a time with the part's wrap-around, only
# clears bits on a program, and fails the call the test names.  The suite
# checks:
#
#   1. the tests pass;
#   2. every line of nor_mx25r.nv ran.  `novo test --cov` counts the lines of
#      the file it is given, so the rules and the tests are joined into one
#      file, the rules first, and the lines the report names are looked up in
#      the rules' range;
#   3. the lines of the driver that reaches the QSPI, nrf_qspi_nor.nv, are
#      not here: tests/qspi.sh measures them on the board.
#
# Needs no board.  The compiler is $NOVO, or bin/novo in the repository this
# package sits in.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PKG/../../../../.." && pwd)"
NOVO="${NOVO:-$REPO/bin/novo}"
RULES="$PKG/../../blocks/nor_mx25r.nv"
TESTS="$HERE/nor_mx25r_tests.nv"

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
echo "  bsp-nrf52840-dk — the rules of the external flash, on the host"
echo "══════════════════════════════════════════"

[ -x "$NOVO" ] || { echo "ERROR: $NOVO not found — build first" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bsp_dk_qspi_host_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# ── 1. the tests ───────────────────────────────────────────────────────────
echo ""
echo "1. the tests, over the simulated part"
mkdir -p "$WORK/split"
cp "$RULES" "$TESTS" "$WORK/split/"
out=$(cd "$WORK/split" && "$NOVO" test nor_mx25r_tests.nv 2>&1); rc=$?
n=$(sed -n 's/^ *\([0-9]*\) passed, 0 failed$/\1/p' <<< "$out")
if [ "$rc" = 0 ] && [ -n "$n" ] && [ "$n" -ge 9 ]; then
  pass "the rules, in their own module, pass $n tests"
else
  fail "the tests" "$(tail -15 <<< "$out")"
  finish
fi

# ── 2. coverage ────────────────────────────────────────────────────────────
echo ""
echo "2. every line of nor_mx25r.nv ran"
mkdir -p "$WORK/one"
{ cat "$RULES"; echo; sed -e '/^use nor_mx25r$/d' -e 's/nor_mx25r\.//g' "$TESTS"; } > "$WORK/one/joined_tests.nv"
rules_lines=$(wc -l < "$RULES")
out=$(cd "$WORK/one" && "$NOVO" test --cov=report --report=text joined_tests.nv 2>&1); rc=$?
uncovered=$(sed -n 's/^ *Lines uncovered: *//p' <<< "$out")
inside=""
for l in $uncovered; do
  if [ "$l" -le "$rules_lines" ]; then inside="$inside $l"; fi
done
if [ "$rc" = 0 ] && [ -z "$inside" ]; then
  pass "all $rules_lines lines of nor_mx25r.nv with a statement ran: $(sed -n 's/^ *Lines: *//p' <<< "$out"), the rest the tests' own"
else
  fail "lines of nor_mx25r.nv that did not run:${inside:- none named}" "$(tail -8 <<< "$out")"
fi
if [ -z "$uncovered" ]; then
  pass "and no line of the tests' simulated part was left unrun"
else
  fail "lines of the joined file that did not run: $uncovered"
fi

finish
