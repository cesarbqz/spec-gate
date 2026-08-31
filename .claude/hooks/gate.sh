#!/usr/bin/env bash
# spec-gate: blocks Write/Edit of code when there is no approved PLAN.md.
set -euo pipefail

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
CONFIG_FILE="$PROJECT_DIR/.claude/config/enforcement.json"
FORCED_ADAPTER=""

# Adapters live next to this script, not in the inspected project: the gate may
# be asked about a directory that has no spec-gate installed. Resolved by
# parameter expansion rather than cd+pwd, which would fork a subshell on every
# Write.
ADAPTER_DIR="${BASH_SOURCE[0]%/*}/../adapters"

# SPEC_GATE_ADAPTER_DIR exists so the suites can point the gate at stub
# adapters. Nothing in normal operation sets it.
ADAPTER_DIR="${SPEC_GATE_ADAPTER_DIR:-$ADAPTER_DIR}"

ADAPTER_NAME="native"
ADAPTER_REASON=""
ADAPTER_FILE=""
ADAPTER_LOADED=0

# Detection: an explicit `adapter` key wins over everything. Otherwise the shape
# of the project decides. openspec/ wins over PLAN.md when both are present,
# because a project carrying both is an OpenSpec project that also has a stray
# plan far more often than the reverse -- and the choice is announced, never
# silent.
detect_adapter() {
  if [ -n "$FORCED_ADAPTER" ]; then
    ADAPTER_NAME="$FORCED_ADAPTER"
    ADAPTER_REASON="forced by the adapter key in .claude/config/enforcement.json"
  elif [ -d "$PROJECT_DIR/openspec" ]; then
    ADAPTER_NAME="openspec"
    ADAPTER_REASON="openspec/ exists at the project root"
    if [ -f "$PROJECT_DIR/PLAN.md" ]; then
      echo "[spec-gate] Both openspec/ and PLAN.md are present; using the openspec adapter. Set \"adapter\": \"native\" in .claude/config/enforcement.json to override." >&2
    fi
  elif [ -f "$PROJECT_DIR/PLAN.md" ]; then
    ADAPTER_NAME="native"
    ADAPTER_REASON="PLAN.md exists at the project root"
  else
    ADAPTER_NAME="native"
    ADAPTER_REASON="no format detected, falling back to native"
  fi
  ADAPTER_INFO=" Active adapter: $ADAPTER_NAME ($ADAPTER_REASON)."
  ADAPTER_FILE="$ADAPTER_DIR/$ADAPTER_NAME.sh"
}

load_adapter() {
  ADAPTER_LOADED=0
  if [ -f "$ADAPTER_FILE" ]; then
    # errexit is lifted around the source on purpose. In bash 3.2 a failing
    # command inside a sourced file aborts the caller even when the source sits
    # in an `if` condition, so a broken adapter would make the gate exit with
    # that command's status instead of blocking with an explanation. Output is
    # discarded because a well-formed adapter only defines functions.
    set +e
    # shellcheck disable=SC1090 -- the path is computed at runtime
    . "$ADAPTER_FILE" >/dev/null 2>&1
    ADAPTER_RC=$?
    set -e
    if [ "$ADAPTER_RC" -eq 0 ]; then
      ADAPTER_LOADED=1
    fi
  fi
}

adapter_is_usable() {
  [ "$ADAPTER_LOADED" -eq 1 ] \
    && declare -F adapter_status >/dev/null 2>&1 \
    && declare -F adapter_core_paths >/dev/null 2>&1
}

# `explain` is the manual entry point: it reports what the gate would decide and
# why, without touching stdin, without writing anything, and always exiting 0.
# It never runs on the hook path, so it can afford the forks the hook cannot.
if [ "${1:-}" = "explain" ]; then
  if [ -f "$CONFIG_FILE" ]; then
    FORCED_ADAPTER="$(CFG="$CONFIG_FILE" python3 -c '
import json, os
try:
    v = json.load(open(os.environ["CFG"])).get("adapter")
    print(v if isinstance(v, str) else "")
except Exception:
    print("")
' 2>/dev/null || printf '')"
  fi
  detect_adapter
  load_adapter

  printf 'spec-gate: explain\n\n'
  printf 'Project:  %s\n' "$PROJECT_DIR"
  printf 'Adapter:  %s (%s)\n' "$ADAPTER_NAME" "$ADAPTER_REASON"
  printf 'File:     %s\n\n' "$ADAPTER_FILE"

  if ! adapter_is_usable; then
    printf 'The adapter could not be loaded, or does not implement the interface.\n'
    printf 'Every write would be blocked. Reinstall spec-gate, or set the adapter\n'
    printf 'key in .claude/config/enforcement.json to one that exists.\n'
    exit 0
  fi

  if declare -F adapter_explain >/dev/null 2>&1; then
    ADAPTER_EXPLAIN=""
    adapter_explain "$PROJECT_DIR"
    printf '%s\n\n' "$ADAPTER_EXPLAIN"
  fi

  ADAPTER_RESULT=""
  adapter_status "$PROJECT_DIR"
  case "$ADAPTER_RESULT" in
    allow)   printf 'Verdict:  writes are ENABLED.\n' ;;
    block:*) printf 'Verdict:  writes are BLOCKED (%s).\n\n%s\n' \
                    "$(printf '%s' "${ADAPTER_RESULT#block:}" | cut -d" " -f1)" \
                    "${ADAPTER_RESULT#* }" ;;
    *)       printf 'Verdict:  writes are BLOCKED (the adapter answered something unrecognized).\n' ;;
  esac
  exit 0
fi

# Everything below is the hook path. stdin is read here and not before, so
# `explain` never waits on a terminal.
INPUT="$(cat)"

# A single python3 spawn for all the structured work: parse the event (Write and
# Edit carry the path in file_path, NotebookEdit in notebook_path), read
# enforcement.json, and normalize paths -- resolving symlinks -- so the event
# path can be compared against the project. The gate runs on every Write/Edit,
# so every spawn is paid in latency: the budget is one.
#
# Output protocol: key=value lines.
#   status      ok | badjson | nopath | badpath
#   mode        hard | warn | off (defaults to hard on any problem)
#   file_path   the raw path from the event
#   rel         path relative to PROJECT_DIR (empty when it falls outside)
#   in_project  1 | 0
#   wmode       default | list  (list when always_writable is a valid list)
#   writable    one pattern per line, only with wmode=list
#   adapter     only when enforcement.json forces one
PARSED="$(printf '%s' "$INPUT" | CFG="$CONFIG_FILE" PROJ="$PROJECT_DIR" python3 -c '
import json, os, sys

out = []
def emit(k, v):
    out.append("%s=%s" % (k, v))

cfg = os.environ.get("CFG", "")
proj = os.environ.get("PROJ", "")

mode = "hard"
wmode = "default"
pats = []
if cfg and os.path.isfile(cfg):
    try:
        data = json.load(open(cfg))
    except Exception:
        data = None
    if isinstance(data, dict):
        m = data.get("mode", "hard")
        if isinstance(m, str) and m:
            mode = m
        aw = data.get("always_writable")
        if isinstance(aw, list):
            wmode = "list"
            pats = [p for p in aw if isinstance(p, str) and p]
        forced = data.get("adapter")
        if isinstance(forced, str) and forced:
            emit("adapter", forced)
emit("mode", mode)

status = "ok"
path = ""
try:
    ev = json.load(sys.stdin)
    ti = ev.get("tool_input") if isinstance(ev, dict) else None
    if not isinstance(ti, dict):
        ti = {}
    path = ti.get("file_path") or ti.get("notebook_path") or ""
    if not isinstance(path, str):
        path = ""
    if not path:
        status = "nopath"
except Exception:
    status = "badjson"

# The protocol is line based: a path containing a newline would break it, so it
# is rejected outright rather than parsed into something silently wrong.
if "\n" in path or "\r" in path:
    status = "badpath"
    path = ""

rel = ""
in_project = "0"
if status == "ok" and proj:
    try:
        r = os.path.relpath(os.path.realpath(path), os.path.realpath(proj))
        if r != os.pardir and not r.startswith(os.pardir + os.sep):
            in_project = "1"
            rel = r
    except Exception:
        pass

emit("status", status)
emit("file_path", path)
emit("rel", rel)
emit("in_project", in_project)
emit("wmode", wmode)
for p in pats:
    if "\n" not in p and "\r" not in p:
        emit("writable", p)

print("\n".join(out))
' 2>/dev/null || true)"

STATUS=""
MODE="hard"
FILE_PATH=""
REL=""
IN_PROJECT="0"
WMODE="default"
WRITABLE=""

while IFS= read -r line; do
  case "$line" in
    status=*)     STATUS="${line#status=}" ;;
    mode=*)       MODE="${line#mode=}" ;;
    file_path=*)  FILE_PATH="${line#file_path=}" ;;
    rel=*)        REL="${line#rel=}" ;;
    in_project=*) IN_PROJECT="${line#in_project=}" ;;
    wmode=*)      WMODE="${line#wmode=}" ;;
    adapter=*)    FORCED_ADAPTER="${line#adapter=}" ;;
    writable=*)   WRITABLE="$WRITABLE${WRITABLE:+
}${line#writable=}" ;;
  esac
done <<PARSED_EOF
$PARSED
PARSED_EOF

# If python3 did not run, the mode was not read either, and assuming hard
# blindly would block a project that turned the gate off on purpose just
# because the PATH changed. The fallback uses only grep, which the rest of the
# script already needs: no new dependency on the degraded path.
if [ -z "$STATUS" ] && [ -f "$CONFIG_FILE" ]; then
  FALLBACK="$(grep -Eo '"mode"[[:space:]]*:[[:space:]]*"(hard|warn|off)"' "$CONFIG_FILE" 2>/dev/null || true)"
  while IFS= read -r line; do
    case "$line" in
      *'"off"')  MODE="off";  break ;;
      *'"warn"') MODE="warn"; break ;;
      *'"hard"') MODE="hard"; break ;;
    esac
  done <<FALLBACK_EOF
$FALLBACK
FALLBACK_EOF
fi

if [ "$MODE" = "off" ]; then
  exit 0
fi

SUFFIX="Current mode: $MODE. To turn this gate off deliberately, the user can set .claude/config/enforcement.json to warn or off (by hand: the gate does not allow editing that file without an approved plan)."

# Single blocking exit point, so warn and hard cannot drift apart depending on
# the reason for the block.
block() {
  echo "$1 $SUFFIX$ADAPTER_INFO" >&2
  if [ "$MODE" = "warn" ]; then
    exit 0
  fi
  exit 2
}

detect_adapter
load_adapter

# An adapter that cannot be loaded, or that does not implement the interface, is
# treated as a block. Failing open here would silently disable the gate for
# whoever has a broken installation -- exactly the person least likely to notice.
if ! adapter_is_usable; then
  block "[spec-gate] Blocked: the '$ADAPTER_NAME' adapter ($ADAPTER_REASON) could not be loaded from $ADAPTER_FILE, or does not implement adapter_core_paths and adapter_status. This is an installation problem, not a spec problem: reinstall spec-gate, or set the adapter key in .claude/config/enforcement.json to one that exists."
fi

# If the block above emitted nothing, python3 never ran. Telling "not installed"
# apart from "installed but failed" changes what the user can do about it.
if [ -z "$STATUS" ]; then
  if command -v python3 >/dev/null 2>&1; then
    STATUS="noparse"
  else
    STATUS="nopython"
  fi
fi

# Fail closed, but with the real cause. A generic message would send someone to
# run spec-first when the problem is the environment or the event, and no spec
# is going to fix that: blocking with the wrong diagnosis is worse than silence.
case "$STATUS" in
  ok)
    ;;
  nopython)
    block "[spec-gate] Blocked: the gate needs python3 to read the event and its configuration, and cannot find it on PATH. This is not a spec or plan problem: install python3 or fix the PATH of the environment running the hook."
    ;;
  noparse)
    block "[spec-gate] Blocked: python3 is on PATH but failed while processing the event, so the gate could not determine which file it was asked about. Check that .claude/config/enforcement.json is readable and that the hook receives the event on stdin."
    ;;
  badjson)
    block "[spec-gate] Blocked: the PreToolUse event did not parse as JSON, so the gate does not know which file to decide about. This is a hook or environment problem, not a problem with the spec process."
    ;;
  nopath)
    block "[spec-gate] Blocked: the PreToolUse event parsed but carries neither file_path nor notebook_path, so there is no path to evaluate. This is a hook or environment problem, not a problem with the spec process."
    ;;
  badpath)
    block "[spec-gate] Blocked: the event path contains a newline, which the gate cannot process safely. Rename the file."
    ;;
  *)
    block "[spec-gate] Blocked: the gate could not determine the state of the event (unknown status: '$STATUS')."
    ;;
esac

# Non-configurable core: these files are the mechanism for unblocking everything
# else, so no configuration may leave them on the blocked side. Without this, a
# badly built always_writable would deadlock the project (you could not even
# edit the PLAN.md that unlocks the gate).
#
# Matched ONLY against the project-relative path: unanchored, */specs/* would
# exempt any path on the filesystem containing /specs/, including a source
# directory named that way and any file outside the project.
#
# The root specs/ directory is this scaffold's convention and goes in whole.
# Deeper down, only the documents count, by name (SPEC.md, PLAN.md,
# CONSTITUTION.md): a nested */specs/* cannot tell a subproject's specs/ in a
# monorepo from a src/specs/ that is code, and exempting code is exactly what
# has to be avoided.
if [ "$IN_PROJECT" = "1" ] && [ "$ADAPTER_LOADED" -eq 1 ]; then
  ADAPTER_CORE_PATHS=""
  adapter_core_paths
  while IFS= read -r corepat; do
    [ -z "$corepat" ] && continue
    # shellcheck disable=SC2254 -- $corepat must expand as a glob
    case "$REL" in
      $corepat) exit 0 ;;
    esac
  done <<CORE_EOF
$ADAPTER_CORE_PATHS
CORE_EOF
fi

# The remaining exemptions are configurable through always_writable in
# enforcement.json. When the key is absent (or is not a list), this default is
# used. Note it deliberately does NOT include a catch-all *.md, nor the rest of
# .claude/: the gate's configuration, this very script and the settings.json
# that registers it stay subject to the gate like any other code file, so the
# agent cannot turn its own enforcement off. Skills do pass, because they are
# documentation of the process and not the mechanism that enforces it.
DEFAULT_WRITABLE='README.md
*/README.md
CLAUDE.md
*/CLAUDE.md
docs/*.md
*/docs/*.md
.claude/skills/*
*/.claude/skills/*'

if [ "$WMODE" != "list" ]; then
  WRITABLE="$DEFAULT_WRITABLE"
fi

# Unlike the core, configurable exemptions are tested against the relative path
# AND the absolute one. That is the settled contract, not a migration bridge:
# matching the absolute path is the only way to exempt something outside the
# project (always_writable: ["/etc/*"]), which is the escape hatch for the
# outside-the-project block. The asymmetry with the core is deliberate: the core
# is what configuration must not be able to weaken, the list is the user's call.
while IFS= read -r pat; do
  [ -z "$pat" ] && continue
  # shellcheck disable=SC2254 -- $pat must expand as a glob
  case "$FILE_PATH" in
    $pat) exit 0 ;;
  esac
  if [ "$IN_PROJECT" = "1" ]; then
    # shellcheck disable=SC2254 -- same
    case "$REL" in
      $pat) exit 0 ;;
    esac
  fi
done <<WRITABLE_EOF
$WRITABLE
WRITABLE_EOF

# A path outside the project cannot be evaluated against the plan: the plan
# authorizes work inside this repo, not anywhere on the filesystem. It is
# blocked after always_writable, so an absolute pattern stays the explicit
# escape hatch.
if [ "$STATUS" = "ok" ] && [ "$IN_PROJECT" != "1" ]; then
  block "[spec-gate] Blocked: $FILE_PATH is outside the project ($PROJECT_DIR), so the gate cannot evaluate it against the plan. If this write is intentional, add it to always_writable in .claude/config/enforcement.json."
fi

# The verdict on the unit of work belongs to the adapter: gate.sh no longer
# knows what a plan looks like. The adapter publishes its answer in
# ADAPTER_RESULT rather than on stdout, so reading it costs no subshell.
ADAPTER_RESULT=""
adapter_status "$PROJECT_DIR"

case "$ADAPTER_RESULT" in
  allow)
    exit 0
    ;;
  block:*)
    block "${ADAPTER_RESULT#* }"
    ;;
  *)
    block "[spec-gate] Blocked: the '$ADAPTER_NAME' adapter answered something the gate does not understand (expected 'allow' or 'block:<code>', got: '$ADAPTER_RESULT'). Treated as a block so a broken adapter cannot silently disable the gate."
    ;;
esac
