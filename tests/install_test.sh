#!/usr/bin/env bash
# Test suite for install.sh
# Usage: bash tests/install_test.sh
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL="$REPO_DIR/install.sh"

PASS=0
FAIL=0
LAST_OUT=""

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

new_dest() { mktemp -d "$TMPROOT/dest.XXXXXX"; }

# install_into <dest> -- runs install.sh, leaving its output in LAST_OUT.
install_into() {
  local rc
  LAST_OUT="$(bash "$INSTALL" "$1" 2>&1)"
  rc=$?
  return $rc
}

ok()   { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        %s\n' "$1" "${2:-}"; }

assert_exists() { # <path> <name>
  if [ -e "$1" ]; then ok "$2"; else bad "$2" "does not exist: $1"; fi
}

assert_file_contains() { # <path> <substring> <name>
  if [ -f "$1" ] && grep -qF "$2" "$1"; then ok "$3"; else bad "$3" "$1 does not contain '$2'"; fi
}

assert_out_contains() { # <substring> <name>
  case "$LAST_OUT" in
    *"$1"*) ok "$2" ;;
    *) bad "$2" "output does not mention '$1'. It was: $LAST_OUT" ;;
  esac
}

# ------------------------------------------------ clean destination ---

echo "clean destination"
D="$(new_dest)"
install_into "$D"
assert_exists "$D/.claude/hooks/gate.sh"              "copies hooks/"
assert_exists "$D/.claude/config/enforcement.json"    "copies config/"
assert_exists "$D/.claude/skills/spec-first/SKILL.md" "copies skills/"
assert_exists "$D/.claude/settings.json"              "copies settings.json"
assert_exists "$D/.claude/adapters/native.sh"         "copies adapters/native.sh"
assert_exists "$D/.claude/adapters/openspec.sh"       "copies adapters/openspec.sh"
if [ -x "$D/.claude/adapters/native.sh" ]; then ok "adapters end up executable"; else bad "adapters end up executable"; fi
assert_exists "$D/templates/SPEC.md.tmpl"             "copies templates/"
assert_exists "$D/docs/enforcement.md"                "copies docs/"
assert_exists "$D/CLAUDE.md"                          "copies CLAUDE.md"
assert_exists "$D/specs"                              "creates specs/"
if [ -x "$D/.claude/hooks/gate.sh" ]; then ok "gate.sh ends up executable"; else bad "gate.sh ends up executable"; fi

# ------------------------ destination with an existing settings.json ---

echo
echo "destination that already has .claude/settings.json"
D="$(new_dest)"
mkdir -p "$D/.claude"
printf '{"env": {"MY_VAR": "do not overwrite me"}}\n' > "$D/.claude/settings.json"
install_into "$D"
assert_file_contains "$D/.claude/settings.json" "do not overwrite me" "does NOT overwrite the existing settings.json"
assert_exists "$D/.claude/hooks/gate.sh"              "still copies hooks/"
assert_exists "$D/.claude/config/enforcement.json"    "still copies config/"
assert_exists "$D/.claude/skills/spec-first/SKILL.md" "still copies skills/"
assert_exists "$D/templates/SPEC.md.tmpl"             "still copies templates/"
assert_exists "$D/docs/enforcement.md"                "still copies docs/"
assert_out_contains "settings.json"   "warns about settings.json"
assert_out_contains "PreToolUse"      "prints the hook block to merge"
assert_out_contains "NotebookEdit"    "the printed block carries the current matcher"

# --------------------------------- does not overwrite the user's own ---

echo
echo "destination with its own CLAUDE.md"
D="$(new_dest)"
printf '# My own rules\n' > "$D/CLAUDE.md"
install_into "$D"
assert_file_contains "$D/CLAUDE.md" "My own rules" "does NOT overwrite the existing CLAUDE.md"

echo
echo "reinstall: does not overwrite user state"
# The scaffold gets installed over live projects and reinstalled to update the
# gate. hooks/ is the mechanism and is always updated; config/ and skills/ are
# the user's and are never overwritten.
D="$(new_dest)"
install_into "$D"
printf '{"mode": "warn"}\n' > "$D/.claude/config/enforcement.json"
mkdir -p "$D/.claude/skills/my-skill"
printf 'my own skill\n' > "$D/.claude/skills/my-skill/SKILL.md"
printf 'old gate\n' > "$D/.claude/hooks/gate.sh"
printf 'old adapter\n' > "$D/.claude/adapters/native.sh"
install_into "$D"
assert_file_contains "$D/.claude/config/enforcement.json" '"mode": "warn"' "does NOT overwrite enforcement.json on reinstall"
assert_file_contains "$D/.claude/skills/my-skill/SKILL.md" "my own skill"  "does NOT overwrite a user-owned skill"
if cmp -s "$REPO_DIR/.claude/hooks/gate.sh" "$D/.claude/hooks/gate.sh"; then
  ok "DOES update gate.sh on reinstall"
else
  bad "DOES update gate.sh on reinstall" "gate.sh ended up different from the scaffold one"
fi
if [ -x "$D/.claude/hooks/gate.sh" ]; then ok "gate.sh stays executable after reinstall"; else bad "gate.sh stays executable after reinstall"; fi
# Adapters are mechanism, like hooks: a reinstall has to refresh them, or the
# gate ends up asking an outdated adapter about a format it no longer parses.
if cmp -s "$REPO_DIR/.claude/adapters/native.sh" "$D/.claude/adapters/native.sh"; then
  ok "DOES update the adapters on reinstall"
else
  bad "DOES update the adapters on reinstall" "native.sh ended up different from the scaffold one"
fi

echo
echo "reinstall: reports what it preserved"
D="$(new_dest)"
install_into "$D"
printf '{"mode": "warn"}\n' > "$D/.claude/config/enforcement.json"
install_into "$D"
assert_out_contains "Preserved"       "reports that it preserved files"
assert_out_contains "enforcement.json"  "names the preserved file that differs"

# A preserved skill that is identical to the scaffold's is not news: knowing
# something unchanged was not updated adds nothing.
D="$(new_dest)"
install_into "$D"
install_into "$D"
case "$LAST_OUT" in
  *Preserved*) bad "reports nothing when nothing differs" "it mentioned Preserved. Output: $LAST_OUT" ;;
  *) ok "reports nothing when nothing differs" ;;
esac

echo
echo "usage errors"
LAST_OUT="$(bash "$INSTALL" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then ok "exits with an error when given no arguments"; else bad "exits with an error when given no arguments" "it exited 0"; fi
LAST_OUT="$(bash "$INSTALL" "$TMPROOT/does-not-exist" 2>&1)"; RC=$?
if [ "$RC" -ne 0 ]; then ok "exits with an error on a missing destination"; else bad "exits with an error on a missing destination" "it exited 0"; fi

echo
echo "-----------------------------------------"
printf 'passed: %s   failed: %s\n' "$PASS" "$FAIL"
[ "$FAIL" -gt 0 ] && exit 1
exit 0
