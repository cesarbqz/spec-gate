#!/usr/bin/env bash
# Runs every suite in the scaffold.
# Usage: bash tests/run.sh
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITES="gate_test.sh openspec_test.sh install_test.sh"

TOTAL_PASS=0
TOTAL_FAIL=0
FAILED_SUITES=""

for suite in $SUITES; do
  echo "==================== $suite ===================="
  out="$(bash "$TESTS_DIR/$suite" 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  echo

  # The last line of every suite is "passed: N   failed: M".
  summary="$(printf '%s\n' "$out" | grep -E '^passed: ' | tail -1)"
  p="$(printf '%s' "$summary" | sed -n 's/^passed: \([0-9]*\).*/\1/p')"
  f="$(printf '%s' "$summary" | sed -n 's/.*failed: \([0-9]*\).*/\1/p')"
  TOTAL_PASS=$((TOTAL_PASS + ${p:-0}))
  TOTAL_FAIL=$((TOTAL_FAIL + ${f:-0}))

  if [ "$rc" -ne 0 ]; then
    FAILED_SUITES="$FAILED_SUITES $suite"
  fi
done

echo "========================================================"
printf 'TOTAL   passed: %s   failed: %s\n' "$TOTAL_PASS" "$TOTAL_FAIL"
if [ -n "$FAILED_SUITES" ]; then
  printf 'failing suites:%s\n' "$FAILED_SUITES"
  exit 1
fi
echo "all green"
exit 0
