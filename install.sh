#!/usr/bin/env bash
# Installs the spec-gate scaffold into another project.
# Usage: ./install.sh /path/to/destination/project
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "Usage: $0 /path/to/destination/project" >&2
  exit 1
fi

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST="$1"

if [ ! -d "$DEST" ]; then
  echo "Destination '$DEST' does not exist." >&2
  exit 1
fi

# Collects the files that already existed in the destination and differ from the
# scaffold, so we can report at the end that they were left as they were.
PRESERVED=""

# copy_without_overwriting <src_dir> <dest_dir> <label> -- copies file by file
# and never overwrites. Used for user state.
copy_without_overwriting() {
  local src="$1" dest="$2" label="$3" rel target
  [ -d "$src" ] || return 0
  while IFS= read -r f; do
    [ -z "$f" ] && continue
    rel="${f#"$src"/}"
    target="$dest/$rel"
    if [ -e "$target" ]; then
      if ! cmp -s "$f" "$target"; then
        PRESERVED="$PRESERVED  $label/$rel
"
      fi
    else
      mkdir -p "$(dirname "$target")"
      cp "$f" "$target"
    fi
  done <<FIND_EOF
$(find "$src" -type f)
FIND_EOF
}

# hooks/ and adapters/ are the gate's mechanism: when you reinstall, that is
# exactly what you want updated, so they are always overwritten. An outdated
# adapter is worse than none -- the gate would keep asking it about a format it
# no longer parses correctly. config/ and skills/ are user state (their
# enforcement mode, their own skills) and are never overwritten: a reinstall
# meant to update the gate should not revert their configuration.
mkdir -p "$DEST/.claude"
for sub in hooks adapters; do
  if [ -d "$SRC_DIR/.claude/$sub" ]; then
    mkdir -p "$DEST/.claude/$sub"
    cp -R "$SRC_DIR/.claude/$sub/." "$DEST/.claude/$sub/"
    chmod 755 "$DEST/.claude/$sub/"*.sh 2>/dev/null || true
  fi
done
copy_without_overwriting "$SRC_DIR/.claude/config" "$DEST/.claude/config" ".claude/config"
copy_without_overwriting "$SRC_DIR/.claude/skills" "$DEST/.claude/skills" ".claude/skills"
echo "Copied .claude/{hooks,adapters,config,skills} to $DEST"

# templates/ and docs/ were already preserved (cp -n); they go through the same
# function so they also show up in the preserved-files notice below.
mkdir -p "$DEST/templates" "$DEST/specs" "$DEST/docs"
copy_without_overwriting "$SRC_DIR/templates" "$DEST/templates" "templates"
copy_without_overwriting "$SRC_DIR/docs" "$DEST/docs" "docs"
if [ ! -e "$DEST/CLAUDE.md" ]; then
  cp "$SRC_DIR/CLAUDE.md" "$DEST/CLAUDE.md"
else
  echo "$DEST/CLAUDE.md already exists, leaving it as is."
fi

if [ -e "$DEST/.claude/settings.json" ]; then
  cat <<'NOTICE'

--------------------------------------------------------------------
NOTICE: the destination already has .claude/settings.json, left alone.
Everything else is installed, but the hook is NOT registered yet.
Merge this block by hand into "hooks" in your settings.json:
--------------------------------------------------------------------
NOTICE
  python3 -c '
import json, sys
src = json.load(open(sys.argv[1]))
print(json.dumps({"hooks": src["hooks"]}, indent=2))' "$SRC_DIR/.claude/settings.json"
  echo "--------------------------------------------------------------------"
else
  cp "$SRC_DIR/.claude/settings.json" "$DEST/.claude/settings.json"
  echo "Copied .claude/settings.json (hook registered)."
fi

# Preserving silently would leave the user unaware that the scaffold carries
# changes they are not receiving, which is the failure mode that shows up right
# after fixing the overwriting. Only files that DIFFER are listed: reporting an
# identical file is not information.
if [ -n "$PRESERVED" ]; then
  echo
  echo "Preserved (already existed and differ from the scaffold):"
  printf '%s' "$PRESERVED"
  echo "Left as they were. Compare by hand if you want the new version."
fi

MODE="$(python3 -c "import json;print(json.load(open('$DEST/.claude/config/enforcement.json')).get('mode','hard'))" 2>/dev/null || echo hard)"
echo
echo "Done. In $DEST: write a SPEC.md with the spec-first skill before touching code. Gate mode: $MODE."
