#!/usr/bin/env bash
# spec-gate native adapter: the format this scaffold ships with.
#
# Unit of work: PLAN.md at the project root, with `Status: approved` and at
# least one unchecked task.
#
# gate.sh sources this file on the hook path and calls the functions directly,
# so the adapter costs zero extra processes. The functions publish their result
# in a global rather than on stdout, because capturing stdout would mean a
# command substitution, and that forks a subshell on every Write. The dispatch
# at the bottom prints those globals so the same functions are usable as
# subcommands when the script is run directly, which is what `gate.sh explain`
# and the tests use.

ADAPTER_NAME="native"
adapter_name() { printf '%s\n' "$ADAPTER_NAME"; }

# Glob patterns, relative to the project, that must always be writable. These
# are the mechanism for unblocking the gate: with no way to write them, the
# project would deadlock.
# Sets ADAPTER_CORE_PATHS to a newline-separated list.
adapter_core_paths() {
  ADAPTER_CORE_PATHS='specs/*
PLAN.md
*/PLAN.md
SPEC.md
*/SPEC.md
CONSTITUTION.md
*/CONSTITUTION.md'
}

# adapter_status <PROJECT_DIR> -- sets ADAPTER_RESULT to `allow`, or to
# `block:<code>` followed by the message. Codes: no-unit, no-tasks, all-done.
adapter_status() {
  local project_dir="${1:-.}"
  local plan_file="$project_dir/PLAN.md"
  local approved=0 pending=0 has_tasks=0

  if [ -f "$plan_file" ] && grep -Eqi '^Status:[[:space:]]*approved[[:space:]]*$' "$plan_file"; then
    approved=1
  fi

  # An approved plan enables writes only while it still has tasks left. Once
  # they are all checked, that plan has served its purpose and stops being an
  # open authorization: the next feature needs its own spec.
  if [ "$approved" -eq 1 ]; then
    if grep -Eq '^[[:space:]]*-[[:space:]]*\[[[:space:]xX]\]' "$plan_file"; then
      has_tasks=1
    fi
    if grep -Eq '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' "$plan_file"; then
      pending=1
    fi
  fi

  if [ "$approved" -eq 1 ] && [ "$pending" -eq 1 ]; then
    ADAPTER_RESULT="allow"
    return 0
  fi

  if [ "$approved" -eq 0 ]; then
    ADAPTER_RESULT="block:no-unit [spec-gate] Blocked: there is no PLAN.md with 'Status: approved' at the project root. Run the spec-first skill (SPEC.md) and then plan-from-spec (PLAN.md) before writing code."
  elif [ "$has_tasks" -eq 0 ]; then
    ADAPTER_RESULT="block:no-tasks [spec-gate] Blocked: PLAN.md is approved but has no task in checkbox format (one '- [ ] Done' line per task). With no tasks there is nothing to enable: check the plan against templates/PLAN.md.tmpl and regenerate it with the plan-from-spec skill."
  else
    ADAPTER_RESULT="block:all-done [spec-gate] Blocked: every task in PLAN.md is checked off, so that plan no longer enables code writes. For the next change start again with the spec-first skill (SPEC.md) and then plan-from-spec."
  fi
}

# adapter_explain <PROJECT_DIR> -- sets ADAPTER_EXPLAIN to a human-readable
# account of the units of work. Only used by `gate.sh explain`, never on the
# hook path, so it can afford to be chatty.
adapter_explain() {
  local project_dir="${1:-.}"
  local plan_file="$project_dir/PLAN.md"
  local total done_n

  if [ ! -f "$plan_file" ]; then
    ADAPTER_EXPLAIN="Unit of work: PLAN.md at the project root.
  PLAN.md does not exist.
  To unblock: run spec-first to write specs/<slug>/SPEC.md, then plan-from-spec."
    return 0
  fi

  if ! grep -Eqi '^Status:[[:space:]]*approved[[:space:]]*$' "$plan_file"; then
    ADAPTER_EXPLAIN="Unit of work: PLAN.md at the project root.
  PLAN.md exists but is not approved.
  To unblock: review it and set Status: approved."
    return 0
  fi

  total="$(grep -Ec '^[[:space:]]*-[[:space:]]*\[[[:space:]xX]\]' "$plan_file" || true)"
  done_n="$(grep -Ec '^[[:space:]]*-[[:space:]]*\[[xX]\]' "$plan_file" || true)"
  ADAPTER_EXPLAIN="Unit of work: PLAN.md at the project root.
  PLAN.md is approved, with $done_n of $total tasks done.
  To unblock: keep at least one task unchecked; when all are done, start the
  next change with spec-first."
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    core-paths) adapter_core_paths; printf '%s\n' "$ADAPTER_CORE_PATHS" ;;
    status)     adapter_status "${2:-$(pwd)}"; printf '%s\n' "$ADAPTER_RESULT" ;;
    name)       adapter_name ;;
    explain)    adapter_explain "${2:-$(pwd)}"; printf '%s\n' "$ADAPTER_EXPLAIN" ;;
    *) printf 'usage: %s {core-paths|status|name|explain} [PROJECT_DIR]\n' "$0" >&2; exit 1 ;;
  esac
fi
