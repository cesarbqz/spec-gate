---
name: review-diff
description: Use before considering a task or a whole spec finished. Reviews the accumulated diff against SPEC.md, PLAN.md and CONSTITUTION.md, looking for drift, undeclared technical debt and uncovered cases. Applies to the native adapter (PLAN.md at the project root); in an OpenSpec project its own skills own this flow instead.
---

# review-diff

## When to use
When finishing a task (or the whole plan), before the user accepts it.

## What to do
1. Look at the complete accumulated diff (`git diff` against the starting point of the task or plan).
2. Contrast it explicitly against: the acceptance criteria in SPEC.md, the task's scope in PLAN.md, and the rules in `CONSTITUTION.md` if it exists (style, error handling, performance limits, security).
3. Point out explicitly: code that was not in the plan, TODOs or edge cases left unresolved, and any design decision the diff made silently that was not in the spec.
4. If the diff is large, summarize it section by section rather than giving a single verdict -- the goal is for the user to understand what changed and why, not just that "it looks fine".
5. Do not self-approve: present the findings and let the user decide whether something needs adjusting before moving on.

## What not to do
- Do not say "all good" without having compared explicitly against spec/plan/constitution.
- Do not hide drift to avoid friction.
