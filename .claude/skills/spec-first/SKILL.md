---
name: spec-first
description: Use at the start of a feature or significant change, before writing code. Turns a conversation about requirements into a reviewable SPEC.md that the user must approve explicitly before anything proceeds. Applies to the native adapter (PLAN.md at the project root); in an OpenSpec project its own skills own this flow instead.
---

# spec-first

## When to use
When the user asks to build something new, or a change of non-trivial scope, and there is no `specs/<slug>/SPEC.md` with `Status: approved` for that work yet.

## What to do
1. Do not generate code yet, not even "just to try it out".
2. Talk with the user to understand: the real problem it solves, the main use cases, what is explicitly out of scope, known technical constraints (language, framework, infra limits), and how it will be verified to work (acceptance criteria).
3. Ask concrete questions, one at a time, whenever something is ambiguous. Do not assume.
4. Write the result to `specs/<slug>/SPEC.md` (build the slug from the feature name) using `templates/SPEC.md.tmpl` as the base.
5. End the file with `Status: draft`.
6. Tell the user explicitly: "This is the spec, review it. Once you approve it I will mark it Status: approved." Do not move to the next step on your own.
7. When the user explicitly confirms approval (not an implicit one), edit the SPEC.md and change `Status: draft` to `Status: approved`.

## What not to do
- Do not write application code in this step.
- Do not mark `Status: approved` unless the user said so explicitly in the conversation.
- Do not jump straight to plan-from-spec without the approval.
