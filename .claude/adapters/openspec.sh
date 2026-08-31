#!/usr/bin/env bash
# spec-gate OpenSpec adapter.
#
# Unit of work: each directory under openspec/changes/. A change enables writes
# when it carries a .spec-gate-approved marker and its tasks.md still has at
# least one unchecked task.
#
# It only reads. It never writes, modifies or validates OpenSpec artifacts, and
# it never shells out to the OpenSpec CLI: starting Node on every Write would be
# unacceptable for a hook, so tasks.md is parsed directly.
#
# Like the native adapter, the functions publish their result in globals so the
# hook path pays no subshell.

ADAPTER_NAME="openspec"
adapter_name() { printf '%s\n' "$ADAPTER_NAME"; }

# The whole openspec/ tree is planning material, never code: proposals, task
# lists, capability specs and metadata. Making all of it writable is what keeps
# spec-gate from deadlocking an OpenSpec project by blocking the very artifacts
# that would approve the work.
adapter_core_paths() {
  ADAPTER_CORE_PATHS='openspec/*'
}

# adapter_status <PROJECT_DIR> -- sets ADAPTER_RESULT to `allow`, or to
# `block:<code>` followed by the message. Codes: no-unit, no-tasks, all-done.
adapter_status() {
  local project_dir="${1:-.}"
  local changes_dir="$project_dir/openspec/changes"
  local d name tasks
  local approved=0 with_tasks=0 with_pending=0

  for d in "$changes_dir"/*/; do
    [ -d "$d" ] || continue
    name="${d%/}"
    name="${name##*/}"
    # OpenSpec parks archived changes under changes/archive/ and skips that
    # directory when listing active ones (listActiveChangeNames). Mirroring the
    # exclusion is what makes an archived change stop enabling writes: the
    # approval marker travels with the directory, so it cannot be relied on to
    # disappear.
    [ "$name" = "archive" ] && continue
    [ -f "$d.spec-gate-approved" ] || continue

    approved=$((approved + 1))
    tasks="$d/tasks.md"
    [ -f "$tasks" ] || continue
    if grep -Eq '^[[:space:]]*-[[:space:]]*\[[[:space:]xX]\]' "$tasks"; then
      with_tasks=$((with_tasks + 1))
    fi
    if grep -Eq '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' "$tasks"; then
      with_pending=$((with_pending + 1))
    fi
  done

  if [ "$with_pending" -gt 0 ]; then
    ADAPTER_RESULT="allow"
    return 0
  fi

  if [ "$approved" -eq 0 ]; then
    ADAPTER_RESULT="block:no-unit [spec-gate] Blocked: no change under openspec/changes/ carries a .spec-gate-approved marker, so no work has been approved yet. Propose the change with openspec-propose, and once you have reviewed its proposal.md and tasks.md, approve it so the marker is written."
  elif [ "$with_tasks" -eq 0 ]; then
    ADAPTER_RESULT="block:no-tasks [spec-gate] Blocked: the approved change under openspec/changes/ has a tasks.md with no checkbox at all (one '- [ ] 1.1 something' line per task). With no tasks there is nothing to enable: fill in tasks.md, or re-run openspec-propose to regenerate it."
  else
    ADAPTER_RESULT="block:all-done [spec-gate] Blocked: every task of the approved change under openspec/changes/ is checked off, so it no longer enables code writes. Archive it with openspec archive and propose the next change with openspec-propose; approving that one writes a fresh .spec-gate-approved marker."
  fi
}

# adapter_explain <PROJECT_DIR> -- sets ADAPTER_EXPLAIN to a human-readable
# account of every active change. Only used by `gate.sh explain`.
adapter_explain() {
  local project_dir="${1:-.}"
  local changes_dir="$project_dir/openspec/changes"
  local d name tasks state archived=0 listed=0
  local out="Units of work: directories under openspec/changes/."

  for d in "$changes_dir"/*/; do
    [ -d "$d" ] || continue
    name="${d%/}"; name="${name##*/}"
    if [ "$name" = "archive" ]; then
      for a in "$d"*/; do
        [ -d "$a" ] && archived=$((archived + 1))
      done
      continue
    fi
    listed=$((listed + 1))
    tasks="$d/tasks.md"
    if [ ! -f "$d.spec-gate-approved" ]; then
      state="not approved (no .spec-gate-approved marker)"
    elif [ ! -f "$tasks" ]; then
      state="approved, but has no tasks.md"
    elif grep -Eq '^[[:space:]]*-[[:space:]]*\[[[:space:]]\]' "$tasks"; then
      state="approved, with pending tasks -- this one enables writes"
    elif grep -Eq '^[[:space:]]*-[[:space:]]*\[[xX]\]' "$tasks"; then
      state="approved, all tasks done"
    else
      state="approved, but tasks.md has no checkboxes"
    fi
    out="$out
  $name: $state"
  done

  if [ "$listed" -eq 0 ]; then
    out="$out
  (no active change)"
  fi
  out="$out
  archived changes (ignored by the gate): $archived
  To unblock: an active change needs a .spec-gate-approved marker and at least
  one unchecked task in its tasks.md."
  ADAPTER_EXPLAIN="$out"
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
