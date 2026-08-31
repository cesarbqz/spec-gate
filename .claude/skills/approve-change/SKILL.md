---
name: approve-change
description: Use in an OpenSpec project to record the user's approval of a change by writing its .spec-gate-approved marker. Only after the user says so explicitly. Applies to the openspec adapter; under the native adapter, approval is Status approved in PLAN.md instead.
---

# approve-change

## When to use
The project uses OpenSpec (there is an `openspec/` directory), a change exists under `openspec/changes/<id>/`, the user has reviewed its `proposal.md` and `tasks.md`, and they have said explicitly that they approve it.

Under the native adapter this skill does not apply: approval there is `Status: approved` in `PLAN.md`, handled by `plan-from-spec`.

## What to do
1. Confirm the change exists and that `openspec/changes/<id>/tasks.md` has at least one unchecked task. Without one, the marker will not enable writes and the gate will report `no-tasks` or `all-done`.
2. Show the user what they are approving: the proposal's goal and the task list. Do not summarize it away -- the point of the pause is that they read it.
3. Only after the user confirms explicitly in the conversation, write `openspec/changes/<id>/.spec-gate-approved` with the date and who approved:

   ```
   approved: 2026-01-15
   by: <the person who approved>
   ```

4. Tell the user the gate is now open for that change, and that it closes again on its own once every task in `tasks.md` is checked off.

## What not to do
- **Never write the marker on your own initiative.** The marker is the whole approval mechanism; creating it without the user having said so defeats the entire point of the gate. An implicit "go ahead" about something else is not approval of the change.
- Do not write it into an archived change under `openspec/changes/archive/`: the gate ignores those on purpose.
- Do not modify, validate or rewrite any OpenSpec artifact. This skill only adds the marker file.
- Do not touch `.claude/config/enforcement.json` to work around a block.
