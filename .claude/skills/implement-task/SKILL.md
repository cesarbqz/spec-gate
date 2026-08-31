---
name: implement-task
description: Use to carry out a single task from an approved PLAN.md. Implements one task at a time, starting with the test, in small reviewable diffs. Applies to the native adapter (PLAN.md at the project root); in an OpenSpec project its own skills own this flow instead.
---

# implement-task

## When to use
There is a `PLAN.md` with `Status: approved` and a specific task (not the whole plan at once) to implement.

## What to do
1. Take a single task from the plan (the next pending one, unless the user asks for another).
2. Write the test that validates it first (or the one that would break if the behaviour were absent). Run it and confirm it fails for the right reason.
3. Implement the minimum code that makes the test pass.
4. Run the full relevant suite, not just the new test.
5. Mark the task done in `PLAN.md` (checkbox) and show the user the complete diff for the task before moving to the next one.
6. Stop there. Do not chain tasks without the user asking -- each task is a review point.

## What not to do
- Do not implement several tasks in one pass without showing the intermediate diff.
- Do not change the scope of the task relative to PLAN.md without saying so -- if the plan needs to change, go back to plan-from-spec.
