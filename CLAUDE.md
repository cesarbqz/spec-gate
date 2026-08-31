# Project instructions (spec-gate)

This repo follows a mandatory spec-driven development process to avoid vibe coding. Before writing or editing any code file (not spec/plan/docs), you have to complete, in order:

The steps below are the **native** flow. If a project has an `openspec/` directory, the gate uses the OpenSpec adapter instead: that project's own skills own the flow, and approval means writing `.spec-gate-approved` into the change via the `approve-change` skill -- never `spec-first`. Run `.claude/hooks/gate.sh explain` to see which adapter is active and why.

1. **spec-first**: discuss the requirements with the user and write `specs/<slug>/SPEC.md` from `templates/SPEC.md.tmpl`. It ends with `Status: draft`, and you ask the user to review it.
2. Wait for the user to say explicitly that they approve the spec. Only then change `Status: draft` to `Status: approved` in the SPEC.md.
3. **plan-from-spec**: turn the approved spec into `PLAN.md` (project root) with numbered tasks, using `templates/PLAN.md.tmpl`. It ends with `Status: draft`.
4. Wait for explicit user approval of the plan. Only then change `Status: draft` to `Status: approved` in `PLAN.md`. That is what lets the `.claude/hooks/gate.sh` hook stop blocking code writes, and only while the plan still has unchecked tasks: once they are all `[x]`, the gate blocks again and the next feature starts over at step 1.
5. **implement-task**: implement one task from the plan at a time, starting with its tests, in small diffs.
6. **review-diff**: before marking a task done, review the complete diff against the spec and the project constitution (`CONSTITUTION.md`, if it exists).

Do not skip these steps even if the user asks you to "just do it quickly" -- explain that the gate exists for exactly that. If they still want to skip it, the decision is to set `.claude/config/enforcement.json` to `"mode": "warn"` or `"off"` explicitly -- that is the user's call, not yours. That file, along with `gate.sh`, the adapters and `settings.json`, is subject to the gate precisely so you cannot turn your own enforcement off: if they need changing, either the user does it by hand, or it goes in as an explicit task of an approved plan.

Before considering any task that touches `gate.sh`, the adapters, `install.sh` or the tests finished, run `bash tests/run.sh` and confirm it is green.

Important: the technical gate (`gate.sh`) only intercepts the Write, Edit and NotebookEdit tools. Do not rewrite this process using Bash to route around it (with `cat > file.go <<EOF` or `sed -i`, say). If you need to touch code through Bash, the same rules in this file still apply.
