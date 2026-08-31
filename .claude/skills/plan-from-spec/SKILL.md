---
name: plan-from-spec
description: Use when a SPEC.md with Status approved exists and needs to become an implementation plan. Produces PLAN.md with numbered, testable tasks; the user must approve it before code writing is enabled. Applies to the native adapter (PLAN.md at the project root); in an OpenSpec project its own skills own this flow instead.
---

# plan-from-spec

## When to use
When there is a `specs/<slug>/SPEC.md` with `Status: approved` but no approved `PLAN.md` at the project root for that work yet.

## What to do
1. Read the whole approved SPEC.md.
2. Break it into small tasks, ordered by dependency, each with: which files it touches, which test validates it, and a size estimate (small/medium). Use `templates/PLAN.md.tmpl`.
3. Every task has to be reviewable in a small diff -- if a task is "rewrite the whole controller", split it.
4. Save the result to `PLAN.md` at the project root with `Status: draft`.
5. Show the plan to the user and ask for explicit approval.
6. The `.claude/hooks/gate.sh` hook blocks code writing while `PLAN.md` does not say `Status: approved` (unless the enforcement mode is warn or off). Do not edit it yourself to get around the block -- wait for the user's real approval.
7. When the user approves, change `Status: draft` to `Status: approved` in `PLAN.md`.

## What not to do
- Do not start implementing before the plan is approved.
- Do not approve the plan on the user's behalf.
