#!/usr/bin/env bash
# Test suite for .claude/hooks/gate.sh
#
# Usage:  bash tests/gate_test.sh
# The binary under test can be overridden with GATE_SH=/path/to/gate.sh, which
# is how you verify the suite really detects a broken gate.
#
# No -e: we want to keep running cases after a failure.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="${GATE_SH:-$REPO_DIR/.claude/hooks/gate.sh}"

PASS=0
FAIL=0
LAST_STDERR=""

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

# ---------------------------------------------------------------- helpers ---

# make_project <mode> [plan-status] [checkbox-state]
# Prints the path of a temporary project. plan-status "-" = no PLAN.md.
make_project() {
  local mode="$1" plan="${2:--}" box="${3:-[ ]}" dir
  dir="$(mktemp -d "$TMPROOT/proj.XXXXXX")"
  mkdir -p "$dir/.claude/config" "$dir/.claude/hooks" "$dir/specs" "$dir/docs"
  printf '{"mode": "%s"}\n' "$mode" > "$dir/.claude/config/enforcement.json"
  if [ "$plan" != "-" ]; then
    printf '# Plan de implementacion\n\nStatus: %s\n\n### 1. a task\n- %s Done\n' \
      "$plan" "$box" > "$dir/PLAN.md"
  fi
  printf '%s' "$dir"
}

# make_plan <project_dir> <status> <body> -- a tailored PLAN.md.
make_plan() {
  printf '# Plan de implementacion\n\nStatus: %s\n\n%s\n' "$2" "$3" > "$1/PLAN.md"
}

# set_writable <project_dir> <json-array> -- rewrites enforcement.json adding
# the always_writable key.
set_writable() {
  local dir="$1" arr="$2" mode
  mode="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("mode","hard"))' "$dir/.claude/config/enforcement.json")"
  printf '{"mode": "%s", "always_writable": %s}\n' "$mode" "$arr" > "$dir/.claude/config/enforcement.json"
}

# run_gate <project_dir> <file_path> -- returns the gate's exit code and
# leaves stderr in LAST_STDERR.
run_gate() {
  local dir="$1" fp="$2" json rc
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": os.environ["FP"]}}))')"
  run_gate_raw "$dir" "$json"
  rc=$?
  return $rc
}

# run_gate_nb <project_dir> <notebook_path> -- NotebookEdit uses another key.
run_gate_nb() {
  local dir="$1" fp="$2" json rc
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "NotebookEdit", "tool_input": {"notebook_path": os.environ["FP"]}}))')"
  run_gate_raw "$dir" "$json"
  rc=$?
  return $rc
}

# run_gate_raw <project_dir> <raw-stdin> -- for testing invalid JSON.
run_gate_raw() {
  local dir="$1" payload="$2" rc
  printf '%s' "$payload" | CLAUDE_PROJECT_DIR="$dir" bash "$GATE" 2>"$TMPROOT/stderr"
  rc=$?
  LAST_STDERR="$(cat "$TMPROOT/stderr")"
  return $rc
}

assert_exit() { # <expected> <actual> <name>
  if [ "$1" = "$2" ]; then
    PASS=$((PASS + 1))
    printf '  ok    %s\n' "$3"
  else
    FAIL=$((FAIL + 1))
    printf '  FAIL  %s\n        expected exit %s, got %s\n' "$3" "$1" "$2"
  fi
}

assert_stderr_contains() { # <substring> <name>
  case "$LAST_STDERR" in
    *"$1"*)
      PASS=$((PASS + 1)); printf '  ok    %s\n' "$2" ;;
    *)
      FAIL=$((FAIL + 1))
      printf '  FAIL  %s\n        stderr does not contain "%s"\n        stderr was: %s\n' "$2" "$1" "$LAST_STDERR" ;;
  esac
}

# assert_mode <file> <expected mode> <name> -- portable across macOS/Linux.
file_mode() {
  stat -f '%OLp' "$1" 2>/dev/null || stat -c '%a' "$1" 2>/dev/null
}

assert_mode() {
  local got
  got="$(file_mode "$1")"
  if [ "$got" = "$2" ]; then
    PASS=$((PASS + 1)); printf '  ok    %s\n' "$3"
  else
    FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        expected mode %s, got %s\n' "$3" "$2" "$got"
  fi
}

assert_stderr_empty() { # <name>
  if [ -z "$LAST_STDERR" ]; then
    PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"
  else
    FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        expected empty stderr, was: %s\n' "$1" "$LAST_STDERR"
  fi
}

# t <name> <expected exit> <project_dir> <file_path>
t() {
  local name="$1" want="$2" dir="$3" fp="$4" got
  run_gate "$dir" "$fp"
  got=$?
  assert_exit "$want" "$got" "$name"
}

# ------------------------------------------------------------------ tests ---

echo "gate.sh under test: $GATE"
echo

echo "hard mode, no PLAN.md"
P="$(make_project hard)"
t "code is blocked"                    2 "$P" "$P/main.go"
assert_stderr_contains "Blocked" "the block message arrives on stderr"
t "a spec always passes"                   0 "$P" "$P/specs/x/SPEC.md"
t "PLAN.md always passes"                0 "$P" "$P/PLAN.md"
t "CONSTITUTION.md always passes"        0 "$P" "$P/CONSTITUTION.md"
t "README.md always passes"              0 "$P" "$P/README.md"
t "CLAUDE.md always passes"              0 "$P" "$P/CLAUDE.md"
t "docs/*.md always passes"              0 "$P" "$P/docs/guia.md"
# The default carries no catch-all *.md: an arbitrary markdown stays gated.
t "an arbitrary .md IS blocked"        2 "$P" "$P/notas.md"
# The gate protects itself: its config, its own script and the settings that
# register it stay subject to the gate like any other code file.
t "enforcement.json IS blocked"         2 "$P" "$P/.claude/config/enforcement.json"
t "gate.sh IS blocked"                  2 "$P" "$P/.claude/hooks/gate.sh"
t "settings.json IS blocked"            2 "$P" "$P/.claude/settings.json"
t "skills/ passes (it is documentation)"     0 "$P" "$P/.claude/skills/foo/SKILL.md"

echo
echo "hard mode, with PLAN.md"
P="$(make_project hard draft)"
t "a draft plan blocks code"        2 "$P" "$P/main.go"
P="$(make_project hard approved)"
t "an approved plan lets code through"     0 "$P" "$P/main.go"
P="$(make_project hard Approved)"
t "Status: Approved (case-insensitive)" 0 "$P" "$P/main.go"

echo
echo "warn mode"
P="$(make_project warn)"
t "warn does not block"                     0 "$P" "$P/main.go"
assert_stderr_contains "Blocked" "warn still warns on stderr"

echo
echo "off mode"
P="$(make_project off)"
t "off does not block"                      0 "$P" "$P/main.go"
assert_stderr_empty "off prints nothing"

echo
echo "edge cases"
P="$(make_project hard)"
run_gate_raw "$P" 'esto no es json'
assert_exit 2 $? "invalid JSON fails closed (blocks)"
P="$(make_project hard approved)"
rm -f "$P/.claude/config/enforcement.json"
t "missing enforcement.json assumes hard"     0 "$P" "$P/main.go"
P="$(make_project hard)"
rm -f "$P/.claude/config/enforcement.json"
t "missing enforcement.json and no plan blocks" 2 "$P" "$P/main.go"

echo
echo "configurable always_writable"
P="$(make_project hard)"
set_writable "$P" '["*.md"]'
t "custom list with *.md lets notes.md through"   0 "$P" "$P/notas.md"
t "custom list does not enable code"             2 "$P" "$P/main.go"

P="$(make_project hard)"
set_writable "$P" '["*.txt"]'
t "custom list without .md blocks README.md"      2 "$P" "$P/README.md"
t "custom list lets its own pattern through"    0 "$P" "$P/notas.txt"

# The core (specs/plan/spec/constitution) is the unlocking mechanism: it
# cannot be disabled by configuration, not even with an empty list.
P="$(make_project hard)"
set_writable "$P" '[]'
t "empty list: PLAN.md still passes"             0 "$P" "$P/PLAN.md"
t "empty list: specs/ still passes"              0 "$P" "$P/specs/x/SPEC.md"
t "empty list: CONSTITUTION.md still passes"     0 "$P" "$P/CONSTITUTION.md"
t "empty list: README.md is blocked"              2 "$P" "$P/README.md"

P="$(make_project hard)"
python3 -c "
import json,sys
p=sys.argv[1]; d=json.load(open(p)); d['always_writable']='not-a-list'
json.dump(d, open(p,'w'))" "$P/.claude/config/enforcement.json"
t "mistyped always_writable falls back to the default"   0 "$P" "$P/README.md"

echo
echo "the plan enables writes only while tasks are pending"
P="$(make_project hard approved '[ ]')"
t "approved + pending task lets through"      0 "$P" "$P/main.go"

P="$(make_project hard approved '[x]')"
t "approved + everything done blocks"              2 "$P" "$P/main.go"
assert_stderr_contains "spec-first" "the completed-plan message points to the next spec"

P="$(make_project hard approved '[X]')"
t "uppercase [X] checkbox counts as done"   2 "$P" "$P/main.go"

P="$(make_project hard approved)"
make_plan "$P" approved '## Tareas

Implement everything at once, no checkboxes.'
t "approved with no checkboxes blocks"            2 "$P" "$P/main.go"
assert_stderr_contains "checkbox" "the message distinguishes a malformed plan"

P="$(make_project hard approved)"
make_plan "$P" approved '### 1. task
  - [ ] Done'
t "an indented checkbox is still detected"        0 "$P" "$P/main.go"

P="$(make_project hard approved)"
make_plan "$P" approved '### 1. one
- [x] Done

### 2. another
- [ ] Done'
t "one done and one pending lets through"       0 "$P" "$P/main.go"

P="$(make_project warn approved '[x]')"
t "warn does not block on a completed plan"          0 "$P" "$P/main.go"
assert_stderr_contains "spec-first" "warn still warns that the plan is complete"

P="$(make_project hard approved '[x]')"
t "a completed plan does not block specs"         0 "$P" "$P/specs/y/SPEC.md"
t "a completed plan does not block PLAN.md itself" 0 "$P" "$P/PLAN.md"

echo
echo "the gate protects itself"
P="$(make_project hard approved)"
t "with a pending plan the gate can be edited" 0 "$P" "$P/.claude/hooks/gate.sh"
# Turning the gate off is still possible, but it is an explicit user decision
# made by editing the file by hand, not something the agent can do alone.
P="$(make_project off)"
t "in off mode nothing blocks"                     0 "$P" "$P/.claude/config/enforcement.json"

echo
echo "hook registration in settings.json"
SETTINGS="$REPO_DIR/.claude/settings.json"
MATCHER="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
hooks = d.get("hooks", {}).get("PreToolUse", [])
print(hooks[0].get("matcher", "") if hooks else "")' "$SETTINGS" 2>/dev/null || printf 'ERROR')"
assert_exit "Write|Edit|NotebookEdit" "$MATCHER" "the matcher covers Write, Edit and NotebookEdit"

HOOKCMD="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(d["hooks"]["PreToolUse"][0]["hooks"][0]["command"])' "$SETTINGS" 2>/dev/null || printf 'ERROR')"
case "$HOOKCMD" in
  *gate.sh) PASS=$((PASS + 1)); printf '  ok    %s\n' "the hook points at gate.sh" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        command: %s\n' "the hook points at gate.sh" "$HOOKCMD" ;;
esac

echo
echo "NotebookEdit (uses notebook_path, not file_path)"
P="$(make_project hard)"
run_gate_nb "$P" "$P/analisis.ipynb"; assert_exit 2 $? "a notebook with no plan is blocked"
P="$(make_project hard approved)"
run_gate_nb "$P" "$P/analisis.ipynb"; assert_exit 0 $? "a notebook with a pending plan passes"
# A working pattern exemption proves the path is really being read, and that
# we are not just looking at a fail-closed with an empty path.
P="$(make_project hard)"
set_writable "$P" '["*.ipynb"]'
run_gate_nb "$P" "$P/analisis.ipynb"; assert_exit 0 $? "a notebook exempted by always_writable passes"
P="$(make_project hard)"
run_gate_nb "$P" "$P/specs/x/nb.ipynb"; assert_exit 0 $? "a notebook inside specs/ passes"

echo
echo "diagnosis of fail-closed cases"
# Every failure blocks, but each states its real cause. A shared "no PLAN.md"
# message would send the user to run spec-first when the problem is the
# environment or the event.
assert_stderr_lacks() { # <substring> <name>
  case "$LAST_STDERR" in
    *"$1"*) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        stderr should not contain "%s"\n        stderr was: %s\n' "$2" "$1" "$LAST_STDERR" ;;
    *) PASS=$((PASS + 1)); printf '  ok    %s\n' "$2" ;;
  esac
}

P="$(make_project hard)"
run_gate_raw "$P" 'esto no es json'
assert_exit 2 $? "invalid JSON blocks"
assert_stderr_contains "did not parse" "the message says the event did not parse"
assert_stderr_lacks "spec-first"   "does not send to spec-first over a broken event"
assert_stderr_lacks "PLAN.md"      "does not blame PLAN.md for a broken event"

run_gate_raw "$P" '{"tool_name": "Write", "tool_input": {}}'
assert_exit 2 $? "an event with no path blocks"
assert_stderr_contains "file_path" "the message names the missing key"
assert_stderr_lacks "spec-first"   "does not send to spec-first over a pathless event"

# A path with a newline would break the parser's key=value protocol: it is
# rejected outright instead of parsing into something wrong.
run_gate_raw "$P" '{"tool_name": "Write", "tool_input": {"file_path": "a\nb.go"}}'
assert_exit 2 $? "a path containing a newline blocks"

# ---- without python3 on PATH ----
# PATH narrowed to a bin holding the minimum the gate uses, minus python3.
NOPY_BIN="$TMPROOT/nopy"
mkdir -p "$NOPY_BIN"
for tool in bash cat grep; do
  ln -sf "$(command -v "$tool")" "$NOPY_BIN/$tool"
done

# run_gate_nopython <project_dir> <file_path>
run_gate_nopython() {
  local dir="$1" fp="$2" json rc
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": os.environ["FP"]}}))')"
  printf '%s' "$json" | PATH="$NOPY_BIN" CLAUDE_PROJECT_DIR="$dir" bash "$GATE" 2>"$TMPROOT/stderr"
  rc=$?
  LAST_STDERR="$(cat "$TMPROOT/stderr")"
  return $rc
}

P="$(make_project hard)"
run_gate_nopython "$P" "$P/main.go"
assert_exit 2 $? "without python3 it blocks"
assert_stderr_contains "python3" "the message names python3 as the cause"
assert_stderr_lacks "spec-first"  "does not send to spec-first over a missing python3"

# The mode is read through a grep fallback when python3 is missing: a broken
# PATH should not block a project that turned the gate off on purpose.
P="$(make_project off)"
run_gate_nopython "$P" "$P/main.go"
assert_exit 0 $? "without python3, mode off still exits 0"
assert_stderr_empty "without python3, mode off prints nothing"

P="$(make_project warn)"
run_gate_nopython "$P" "$P/main.go"
assert_exit 0 $? "without python3, mode warn still exits 0"
assert_stderr_contains "python3" "without python3, mode warn still warns"

# With no enforcement.json there is no mode to read: assume hard and block.
P="$(make_project hard)"
rm -f "$P/.claude/config/enforcement.json"
run_gate_nopython "$P" "$P/main.go"
assert_exit 2 $? "without python3 and without enforcement.json assumes hard"

echo
echo "paths outside the project"
# The gate cannot evaluate a path it has no context for against the plan. It
# blocks, and says so: reusing the "no plan" message would send the user into
# a flow that fixes nothing.
P="$(make_project hard)"
t "an outside path blocks"                   2 "$P" "/etc/hosts"
assert_stderr_contains "outside the project" "the message names the real cause"
assert_stderr_contains "always_writable"    "the message offers the escape hatch"
case "$LAST_STDERR" in
  *spec-first*) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        stderr was: %s\n' "the message does NOT suggest spec-first" "$LAST_STDERR" ;;
  *) PASS=$((PASS + 1)); printf '  ok    %s\n' "the message does NOT suggest spec-first" ;;
esac
# The core cannot exempt files that are not even in the project, however much
# the path happens to contain /specs/.
t "an outside path inside someone else's specs/" 2 "$P" "/etc/specs/cosa.conf"
t "a foreign PLAN.md unlocks nothing"         2 "$P" "/another/project/PLAN.md"

# Escape hatch: an absolute pattern in always_writable does exempt it.
P="$(make_project hard)"
set_writable "$P" '["/etc/*"]'
t "an absolute always_writable exempts the outside path" 0 "$P" "/etc/hosts"

# With an approved plan and pending tasks the outside path stays blocked: the
# plan authorizes writing in the project, not anywhere.
P="$(make_project hard approved)"
t "not even an approved plan lets an outside path through" 2 "$P" "/etc/hosts"

P="$(make_project warn)"
t "warn does not block the outside path"        0 "$P" "/etc/hosts"
assert_stderr_contains "outside the project" "warn still warns about the outside path"

P="$(make_project off)"
t "off does not block the outside path"         0 "$P" "/etc/hosts"
assert_stderr_empty "off prints nothing about the outside path"

echo
echo "always_writable accepts project-relative patterns"
# Configurable exemptions are evaluated against REL or against the absolute
# path. A relative pattern like "src/*.go" cannot match the absolute path, so
# this case only passes if the gate really is comparing against REL.
P="$(make_project hard)"
set_writable "$P" '["src/*.go"]'
t "a relative pattern exempts what it names"      0 "$P" "$P/src/main.go"
t "a relative pattern does not exempt another directory"    2 "$P" "$P/lib/main.go"
t "a relative pattern does not exempt another extension"  2 "$P" "$P/src/main.rs"

echo
echo "the core is anchored to PROJECT_DIR"
# Core patterns are evaluated against the path RELATIVE to the project.
# Unanchored, */specs/* would exempt any path on the filesystem containing
# /specs/, including a source directory that happens to be named that way.
P="$(make_project hard)"
t "src/specs/ is code, NOT core"          2 "$P" "$P/src/specs/handler.go"
t "src/specs/ is not core by the SPEC.md name either" 2 "$P" "$P/src/specs/SPECS.go"
t "specs/ at the root IS core"           0 "$P" "$P/specs/x/SPEC.md"
# The monorepo case has to keep working: a specs/ hanging off a subproject is
# still core.
t "monorepo: services/api/specs/ is core"  0 "$P" "$P/services/api/specs/x/SPEC.md"
t "monorepo: sub/PLAN.md is core"          0 "$P" "$P/services/api/PLAN.md"

# Comparing paths without resolving symlinks would give false negatives: on
# macOS /tmp is a symlink to /private/tmp, so PROJECT_DIR and the event path
# can name the same directory in two different ways.
P="$(make_project hard)"
PLINK="$TMPROOT/plink.$$"
ln -s "$P" "$PLINK"
t "symlink: core through a symlinked PROJECT_DIR" 0 "$PLINK" "$P/specs/x/SPEC.md"
t "symlink: code through a symlinked PROJECT_DIR" 2 "$PLINK" "$P/main.go"

echo
echo "budget: a single python3 spawn"
# The gate runs on every Write/Edit, and a python3 spawn dominates its cost,
# so the declared budget is exactly one. It is measured with a fake python3
# ahead on PATH that records the invocation and delegates to the real one: if
# the gate ever splits back into several calls, this case catches it.
FAKEBIN="$TMPROOT/fakebin"
COUNTF="$TMPROOT/pycount"
mkdir -p "$FAKEBIN"
REALPY="$(command -v python3)"
cat > "$FAKEBIN/python3" <<FAKEPY_EOF
#!/bin/sh
echo spawn >> "$COUNTF"
exec "$REALPY" "\$@"
FAKEPY_EOF
chmod 755 "$FAKEBIN/python3"

# count_spawns <project_dir> <file_path> -- prints how many times gate.sh
# invoked python3. The JSON is built BEFORE touching PATH so the test
# scaffolding's own python3 is not counted.
count_spawns() {
  local dir="$1" fp="$2" json
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": os.environ["FP"]}}))')"
  : > "$COUNTF"
  printf '%s' "$json" | PATH="$FAKEBIN:$PATH" CLAUDE_PROJECT_DIR="$dir" bash "$GATE" >/dev/null 2>&1
  wc -l < "$COUNTF" | tr -d ' '
}

P="$(make_project hard approved)"
assert_exit 1 "$(count_spawns "$P" "$P/main.go")" "happy path: exactly 1 python3 spawn"
P="$(make_project hard)"
assert_exit 1 "$(count_spawns "$P" "$P/main.go")" "blocked path: exactly 1 python3 spawn"

echo
echo "adapter detection"
# set_adapter <project_dir> <name> -- forces an adapter through enforcement.json.
set_adapter() {
  printf '{"mode": "hard", "adapter": "%s"}\n' "$2" > "$1/.claude/config/enforcement.json"
}

# A project with only PLAN.md keeps using the native adapter: its block message
# is the native one.
P="$(make_project hard)"
t "only PLAN.md: native is used"       2 "$P" "$P/main.go"
assert_stderr_contains "PLAN.md" "the native adapter owns the message"
assert_stderr_contains "Active adapter: native" "the message names the active adapter"

# openspec/ wins over PLAN.md, and the choice is announced rather than silent.
P="$(make_project hard approved)"
mkdir -p "$P/openspec/changes"
run_gate "$P" "$P/main.go" || true
assert_stderr_contains "Both openspec/ and PLAN.md" "the overlap is announced on stderr"

# Forcing native brings the plan back into play even with openspec/ present.
P="$(make_project hard approved)"
mkdir -p "$P/openspec/changes"
set_adapter "$P" native
printf '# Implementation plan\n\nStatus: approved\n\n### 1. a task\n- [ ] Done\n' > "$P/PLAN.md"
t "the adapter key forces native"      0 "$P" "$P/main.go"

echo
echo "an adapter that cannot be loaded fails closed"
# Stub adapters live in their own directory; SPEC_GATE_ADAPTER_DIR points the
# gate at them so a broken adapter can be exercised without breaking the repo.
STUBS="$TMPROOT/stub-adapters"
mkdir -p "$STUBS"
printf 'this is not a valid adapter\n' > "$STUBS/garbage.sh"
printf '#!/usr/bin/env bash\nadapter_core_paths() { ADAPTER_CORE_PATHS=""; }\nadapter_status() { ADAPTER_RESULT="something else entirely"; }\n' > "$STUBS/liar.sh"
chmod 755 "$STUBS/garbage.sh" "$STUBS/liar.sh"

# run_gate_stub <project_dir> <file_path>
run_gate_stub() {
  local dir="$1" fp="$2" json rc
  json="$(FP="$fp" python3 -c 'import json, os; print(json.dumps({"tool_name": "Write", "tool_input": {"file_path": os.environ["FP"]}}))')"
  printf '%s' "$json" | SPEC_GATE_ADAPTER_DIR="$STUBS" CLAUDE_PROJECT_DIR="$dir" bash "$GATE" 2>"$TMPROOT/stderr"
  rc=$?
  LAST_STDERR="$(cat "$TMPROOT/stderr")"
  return $rc
}

P="$(make_project hard approved)"
set_adapter "$P" does-not-exist
run_gate_stub "$P" "$P/main.go"
assert_exit 2 $? "a missing adapter blocks"
assert_stderr_contains "does-not-exist" "the message names the missing adapter"
assert_stderr_lacks "spec-first" "a broken adapter is not a spec problem"

P="$(make_project hard approved)"
set_adapter "$P" garbage
run_gate_stub "$P" "$P/main.go"
assert_exit 2 $? "an adapter without the interface blocks"
assert_stderr_contains "adapter_status" "the message names the missing function"

P="$(make_project hard approved)"
set_adapter "$P" liar
run_gate_stub "$P" "$P/main.go"
assert_exit 2 $? "an adapter answering nonsense blocks"
assert_stderr_contains "does not understand" "the message says the answer was not understood"

# Even a broken adapter must not block in off mode: off means off.
P="$(make_project off)"
printf '{"mode": "off", "adapter": "does-not-exist"}\n' > "$P/.claude/config/enforcement.json"
run_gate_stub "$P" "$P/main.go"
assert_exit 0 $? "off wins over a broken adapter"

echo
echo "adapter interface"
# gate.sh delegates the format to an adapter. It is sourced on the hook path
# (zero extra processes), but it must also work as a standalone command: that
# is what explain and these cases use.
ADAPTERS_DIR="$REPO_DIR/.claude/adapters"
assert_exists() { # <path> <name>
  if [ -e "$1" ]; then PASS=$((PASS + 1)); printf '  ok    %s\n' "$2"
  else FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        missing: %s\n' "$2" "$1"; fi
}
assert_exists "$ADAPTERS_DIR/native.sh" "native.sh exists"
assert_mode "$ADAPTERS_DIR/native.sh" 755 "native.sh is 755"

CORE="$(bash "$ADAPTERS_DIR/native.sh" core-paths 2>/dev/null || echo ERROR)"
case "$CORE" in
  *PLAN.md*) PASS=$((PASS + 1)); printf '  ok    %s\n' "core-paths lists PLAN.md" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "core-paths lists PLAN.md" "$CORE" ;;
esac
case "$CORE" in
  *"specs/*"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "core-paths lists specs/" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "core-paths lists specs/" "$CORE" ;;
esac

# status speaks a fixed vocabulary: allow, or block:<code> plus the message.
P="$(make_project hard approved)"
ST="$(bash "$ADAPTERS_DIR/native.sh" status "$P" 2>/dev/null || echo ERROR)"
assert_exit "allow" "$ST" "status says allow on an approved plan with pending tasks"

P="$(make_project hard)"
ST="$(bash "$ADAPTERS_DIR/native.sh" status "$P" 2>/dev/null | head -1 || echo ERROR)"
case "$ST" in
  block:no-unit*) PASS=$((PASS + 1)); printf '  ok    %s\n' "status says block:no-unit with no plan" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "status says block:no-unit with no plan" "$ST" ;;
esac

P="$(make_project hard approved '[x]')"
ST="$(bash "$ADAPTERS_DIR/native.sh" status "$P" 2>/dev/null | head -1 || echo ERROR)"
case "$ST" in
  block:all-done*) PASS=$((PASS + 1)); printf '  ok    %s\n' "status says block:all-done on a finished plan" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "status says block:all-done on a finished plan" "$ST" ;;
esac

P="$(make_project hard approved)"
make_plan "$P" approved 'No checkboxes at all.'
ST="$(bash "$ADAPTERS_DIR/native.sh" status "$P" 2>/dev/null | head -1 || echo ERROR)"
case "$ST" in
  block:no-tasks*) PASS=$((PASS + 1)); printf '  ok    %s\n' "status says block:no-tasks on a malformed plan" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "status says block:no-tasks on a malformed plan" "$ST" ;;
esac

echo
echo "gate.sh explain"
# explain is the manual entry point. It must never read stdin (or it would hang
# on a terminal), never write anything, and always exit 0 -- including in a
# project where no format is detected at all.
explain_in() { # <project_dir>
  CLAUDE_PROJECT_DIR="$1" bash "$GATE" explain </dev/null 2>"$TMPROOT/stderr"
}

P="$(make_project hard approved)"
OUT="$(explain_in "$P")"; assert_exit 0 $? "explain exits 0 on a native project"
case "$OUT" in
  *"Adapter:  native"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain names the native adapter" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain names the native adapter" "$OUT" ;;
esac
case "$OUT" in
  *"PLAN.md exists at the project root"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain gives the detection reason" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain gives the detection reason" "$OUT" ;;
esac
case "$OUT" in
  *"ENABLED"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain reports the verdict" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain reports the verdict" "$OUT" ;;
esac

# A project with no PLAN.md and no openspec/: explain still has to work and say
# it detected nothing, rather than failing.
P="$(make_project hard)"
OUT="$(explain_in "$P")"; assert_exit 0 $? "explain exits 0 with no format detected"
case "$OUT" in
  *"no format detected"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain says no format was detected" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain says no format was detected" "$OUT" ;;
esac
case "$OUT" in
  *BLOCKED*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain reports the blocked verdict" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain reports the blocked verdict" "$OUT" ;;
esac

# It must not modify anything: the project is identical before and after.
P="$(make_project hard approved)"
BEFORE="$(cd "$P" && find . -type f | sort | xargs cksum 2>/dev/null)"
explain_in "$P" >/dev/null
AFTER="$(cd "$P" && find . -type f | sort | xargs cksum 2>/dev/null)"
assert_exit "$BEFORE" "$AFTER" "explain changes nothing on disk"

# A broken adapter must not make explain fail: that is exactly when someone
# runs it.
P="$(make_project hard approved)"
printf '{"mode": "hard", "adapter": "does-not-exist"}\n' > "$P/.claude/config/enforcement.json"
OUT="$(SPEC_GATE_ADAPTER_DIR="$STUBS" CLAUDE_PROJECT_DIR="$P" bash "$GATE" explain </dev/null 2>/dev/null)"
assert_exit 0 $? "explain exits 0 with a broken adapter"
case "$OUT" in
  *"could not be loaded"*) PASS=$((PASS + 1)); printf '  ok    %s\n' "explain diagnoses the broken adapter" ;;
  *) FAIL=$((FAIL + 1)); printf '  FAIL  %s\n        got: %s\n' "explain diagnoses the broken adapter" "$OUT" ;;
esac

echo
echo "script permissions"
assert_mode "$REPO_DIR/.claude/hooks/gate.sh" 755 "gate.sh is 755 (readable and executable by all)"
assert_mode "$REPO_DIR/install.sh"            755 "install.sh is 755 (readable and executable by all)"

# ---------------------------------------------------------------- summary ---

echo
echo "-----------------------------------------"
printf 'passed: %s   failed: %s\n' "$PASS" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
