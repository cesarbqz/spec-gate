#!/usr/bin/env bash
# Test suite for the OpenSpec adapter (.claude/adapters/openspec.sh).
#
# Usage:  bash tests/openspec_test.sh
#
# No -e: we want to keep running cases after a failure.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="${GATE_SH:-$REPO_DIR/.claude/hooks/gate.sh}"
ADAPTER="$REPO_DIR/.claude/adapters/openspec.sh"

PASS=0
FAIL=0
LAST_STDERR=""

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

# ---------------------------------------------------------------- helpers ---

# make_openspec <mode> -- a project shaped like a real OpenSpec one.
make_openspec() {
  local mode="${1:-hard}" dir
  dir="$(mktemp -d "$TMPROOT/os.XXXXXX")"
  mkdir -p "$dir/.claude/config" "$dir/openspec/changes" "$dir/openspec/specs/auth" "$dir/src"
  printf '{"mode": "%s"}\n' "$mode" > "$dir/.claude/config/enforcement.json"
  printf '%s' "$dir"
}

# add_change <project_dir> <id> <approved:yes|no> <tasks-body>
add_change() {
  local dir="$1" id="$2" approved="$3" body="$4" cdir="$1/openspec/changes/$2"
  mkdir -p "$cdir"
  printf '# Proposal\n' > "$cdir/proposal.md"
  printf 'schema: 1\n' > "$cdir/.openspec.yaml"
  printf '## 1. Section\n\n%s\n' "$body" > "$cdir/tasks.md"
  if [ "$approved" = "yes" ]; then
    printf 'approved: 2026-01-15\nby: someone\n' > "$cdir/.spec-gate-approved"
  fi
}

# add_archived <project_dir> <id> -- an approved change with pending tasks, but
# living where OpenSpec puts changes after `openspec archive`.
add_archived() {
  local cdir="$1/openspec/changes/archive/$2"
  mkdir -p "$cdir"
  printf '# Proposal\n' > "$cdir/proposal.md"
  printf '## 1. Section\n\n- [ ] 1.1 still pending\n' > "$cdir/tasks.md"
  printf 'approved: 2026-01-15\nby: someone\n' > "$cdir/.spec-gate-approved"
}

run_gate() {
  local dir="$1" fp="$2" json rc
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": os.environ["FP"]}}))')"
  printf '%s' "$json" | CLAUDE_PROJECT_DIR="$dir" bash "$GATE" 2>"$TMPROOT/stderr"
  rc=$?
  LAST_STDERR="$(cat "$TMPROOT/stderr")"
  return $rc
}

assert_exit() { # <expected> <actual> <name>
  if [ "$1" = "$2" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$3"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        expected exit %s, got %s\n' "$3" "$1" "$2"; fi
}

assert_stderr_contains() { # <substring> <name>
  case "$LAST_STDERR" in
    *"$1"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "$2" ;;
    *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        stderr does not contain "%s"\n        stderr was: %s\n' "$2" "$1" "$LAST_STDERR" ;;
  esac
}

assert_stderr_lacks() { # <substring> <name>
  case "$LAST_STDERR" in
    *"$1"*) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        stderr should not contain "%s"\n        stderr was: %s\n' "$2" "$1" "$LAST_STDERR" ;;
    *) PASS=$((PASS + 1)); printf '  ok    %s\n' "$2" ;;
  esac
}

# status_code <project_dir> -- the bare block code the adapter reports.
status_code() {
  local out
  out="$(bash "$ADAPTER" status "$1" 2>/dev/null | head -1)"
  case "$out" in
    allow) printf 'allow' ;;
    block:*) out="${out#block:}"; printf '%s' "${out%% *}" ;;
    *) printf 'UNKNOWN' ;;
  esac
}

assert_code() { # <expected> <project_dir> <name>
  local got; got="$(status_code "$2")"
  if [ "$1" = "$got" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$3"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        expected %s, got %s\n' "$3" "$1" "$got"; fi
}

t() { # <name> <expected exit> <project_dir> <file_path>
  local name="$1" want="$2" dir="$3" fp="$4" got
  run_gate "$dir" "$fp"; got=$?
  assert_exit "$want" "$got" "$name"
}

# ------------------------------------------------------------------ tests ---

echo "adapter under test: $ADAPTER"
echo

echo "deadlock regression: the artifacts that unlock the gate always pass"
# This is the whole reason the adapter exists. Before it, installing spec-gate
# into an OpenSpec project blocked the very files needed to unblock it.
P="$(make_openspec hard)"
add_change "$P" add-login no '- [ ] 1.1 write the handler'
rm -f "$P/openspec/changes/add-login/.spec-gate-approved"
t "proposal.md always passes"          0 "$P" "$P/openspec/changes/add-login/proposal.md"
t "tasks.md always passes"             0 "$P" "$P/openspec/changes/add-login/tasks.md"
t ".openspec.yaml always passes"       0 "$P" "$P/openspec/changes/add-login/.openspec.yaml"
t "openspec/specs/ always passes"      0 "$P" "$P/openspec/specs/auth/spec.md"
t "but code is still blocked"          2 "$P" "$P/src/auth.ts"

echo
echo "status over active changes"
P="$(make_openspec hard)"
add_change "$P" add-login no '- [ ] 1.1 write the handler'
assert_code no-unit "$P" "no marker at all: no-unit"
t "no marker: code blocked"            2 "$P" "$P/src/auth.ts"

P="$(make_openspec hard)"
add_change "$P" add-login yes '- [ ] 1.1 write the handler'
assert_code allow "$P" "marker plus a pending task: allow"
t "marker plus pending task: code passes" 0 "$P" "$P/src/auth.ts"

P="$(make_openspec hard)"
add_change "$P" add-login yes '- [x] 1.1 write the handler
- [x] 1.2 wire it up'
assert_code all-done "$P" "marker with everything done: all-done"
t "everything done: code blocked"      2 "$P" "$P/src/auth.ts"

P="$(make_openspec hard)"
add_change "$P" add-login yes 'Prose only, no checkboxes here.'
assert_code no-tasks "$P" "marker with no checkbox: no-tasks"

# OpenSpec numbers its tasks; the parser must not only understand "- [ ] Done".
P="$(make_openspec hard)"
add_change "$P" add-login yes '- [x] 1.1 done bit
- [ ] 1.2 pending bit'
assert_code allow "$P" "OpenSpec numbering (- [x] 1.1 text) is parsed"

# Many changes can be active at once; one usable change is enough.
P="$(make_openspec hard)"
add_change "$P" done-one yes '- [x] 1.1 finished'
add_change "$P" live-one yes '- [ ] 1.1 still going'
assert_code allow "$P" "one complete and one pending change: allow"

echo
echo "an archived change does not enable writes"
# OpenSpec archives with fs.rename over the whole directory, so the marker
# travels with it. What stops an archived change from enabling writes is
# excluding archive/ from the enumeration, exactly as OpenSpec itself does.
P="$(make_openspec hard)"
add_archived "$P" 2026-01-15-add-login
assert_code no-unit "$P" "an archived change alone reports no-unit"
t "an archived change does not enable code" 2 "$P" "$P/src/auth.ts"

P="$(make_openspec hard)"
add_change "$P" add-login yes '- [ ] 1.1 still going'
add_archived "$P" 2026-01-15-old-one
assert_code allow "$P" "an active change still counts alongside an archived one"

echo
echo "vocabulary of the openspec adapter"
P="$(make_openspec hard)"
add_change "$P" add-login no '- [ ] 1.1 write the handler'
run_gate "$P" "$P/src/auth.ts"
assert_stderr_lacks "spec-first" "no openspec message sends you to spec-first"
assert_stderr_contains "openspec/changes/" "the message speaks in openspec paths"
assert_stderr_contains ".spec-gate-approved" "the message names the approval marker"
assert_stderr_contains "openspec-propose" "the message names the openspec command"
assert_stderr_contains "Active adapter: openspec" "the message names the active adapter"
assert_stderr_contains "openspec/ exists" "the message says why that adapter was picked"

P="$(make_openspec hard)"
add_change "$P" add-login yes '- [x] 1.1 all finished'
run_gate "$P" "$P/src/auth.ts"
assert_stderr_contains "archive" "the all-done message mentions archiving"
assert_stderr_lacks "spec-first" "not even all-done sends you to spec-first"

echo
echo "gate.sh explain under the openspec adapter"
P="$(make_openspec hard)"
add_change "$P" add-login yes '- [ ] 1.1 still going'
add_change "$P" add-billing no '- [ ] 1.1 not approved'
add_archived "$P" 2026-01-15-old-one
OUT="$(CLAUDE_PROJECT_DIR="$P" bash "$GATE" explain </dev/null 2>/dev/null)"
assert_exit 0 $? "explain exits 0 on an openspec project"
case "$OUT" in
  *"Adapter:  openspec"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain names the openspec adapter" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain names the openspec adapter" "$OUT" ;;
esac
case "$OUT" in
  *"add-login: approved, with pending tasks"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain lists the enabling change" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain lists the enabling change" "$OUT" ;;
esac
case "$OUT" in
  *"add-billing: not approved"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain lists the unapproved change" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain lists the unapproved change" "$OUT" ;;
esac
case "$OUT" in
  *"archived changes (ignored by the gate): 1"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain counts archived changes separately" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain counts archived changes separately" "$OUT" ;;
esac

echo
echo "modes still apply"
P="$(make_openspec warn)"
add_change "$P" add-login no '- [ ] 1.1 write the handler'
t "warn does not block"                0 "$P" "$P/src/auth.ts"
assert_stderr_contains "Blocked" "warn still warns"

P="$(make_openspec off)"
add_change "$P" add-login no '- [ ] 1.1 write the handler'
t "off does not block"                 0 "$P" "$P/src/auth.ts"

# ---------------------------------------------------------------- summary ---

echo
echo "-----------------------------------------"
printf 'passed: %s   failed: %s\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
