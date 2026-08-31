# spec-gate

An enforcement gate for Claude Code / Cowork that **prevents** the agent from writing code until the work has been specified and approved -- rather than merely advising it to. It mounts on top of whichever spec-driven flow you already use.

Spec Kit, BMAD and OpenSpec all describe a process. None of them enforces one: compliance rests on the model choosing to obey. spec-gate is the missing half -- a `PreToolUse` hook that blocks the write tools outright. Its own minimal format ships in the box, so it works standalone too.

## What it ships

- `.claude/settings.json` + `.claude/hooks/gate.sh`: a `PreToolUse` hook that blocks the `Write`, `Edit` and `NotebookEdit` tools until the active adapter reports approved work with something still left to do. The artifacts that record that approval can always be written -- they are the mechanism for unblocking everything else. Everything is evaluated relative to the project, and a path outside it is blocked even when the work is approved.
- `.claude/config/enforcement.json`: the gate's mode (`hard` blocks, `warn` warns, `off` disables) and the optional `always_writable` list of exempt patterns, configurable without touching the script.
- `tests/`: pure bash suites for the gate and the installer. `bash tests/run.sh` runs everything.
- `.claude/adapters/`: one adapter per supported flow. `native.sh` (this scaffold's own `PLAN.md` format) and `openspec.sh` (OpenSpec's `openspec/changes/`). The gate knows no format itself; it asks the adapter.
- `.claude/skills/`: four skills for the native flow -- `spec-first`, `plan-from-spec`, `implement-task`, `review-diff` -- plus `approve-change` for recording approval under OpenSpec.
- `templates/`: templates for `SPEC.md`, `PLAN.md` and `CONSTITUTION.md`.
- `CLAUDE.md`: project-level instructions so the agent knows the process the moment it opens the repo.
- `install.sh`: copies this scaffold (`.claude/`, `templates/`, `docs/`, `CLAUDE.md`) into another existing project, and is safe to re-run to update it. It never overwrites your configuration, your skills, or a `settings.json` or `CLAUDE.md` you already have.
- `docs/enforcement.md`: how the hook works internally, and its limitations.

## How to use it

### As a new project

Open Claude Code or Cowork directly in this folder. When you ask for any feature, the agent should activate the `spec-first` skill before touching code (and if it does not do so on its own, tell it explicitly: "use the spec-first skill before programming").

### To install it into an existing project

```bash
./install.sh /path/to/your/project
```

This copies `.claude/`, `templates/`, `docs/` and `CLAUDE.md` into the destination. If the destination already has a `.claude/settings.json`, it is left alone: everything else still gets installed and the hook block is printed for you to merge by hand into whatever you already have configured.

**Reinstalling is how the gate gets updated**, and it is safe to run over a live project: `.claude/hooks/` is always overwritten (it is the mechanism), but `.claude/config/`, `.claude/skills/`, `templates/`, `docs/`, `settings.json` and `CLAUDE.md` are never overwritten. Updating the gate does not revert your enforcement mode or delete a skill of your own. At the end it lists the files it preserved that **differ** from the scaffold, so you know a newer version exists that you are not receiving.

## Which flow it mounts on

The adapter is detected automatically, and you never need to know the word "adapter" until something blocks -- every block message names the active adapter and why it was picked.

| your project has | adapter | unit of work | approving it means |
|---|---|---|---|
| `openspec/` | `openspec` | each directory under `openspec/changes/` | writing `.spec-gate-approved` into that change |
| `PLAN.md` | `native` | `PLAN.md` at the root | setting `Status: approved` in it |
| both | `openspec` wins, and says so on stderr | | |
| neither | `native` | | |

Force one with `{"adapter": "native"}` in `.claude/config/enforcement.json`.

To see what the gate would decide and why, without triggering it:

```bash
.claude/hooks/gate.sh explain
```

It prints the detected adapter, the reason, every unit of work with its state, and what concretely is missing to unblock writes. It changes nothing and always exits 0.

## The native flow

1. **spec-first**: a conversation about requirements -> `specs/<slug>/SPEC.md` with `Status: draft`. You review it and say explicitly that you approve -> the agent changes it to `Status: approved`.
2. **plan-from-spec**: the approved spec becomes `PLAN.md` (repo root) with small numbered tasks, `Status: draft`. You approve it -> `Status: approved`. Only now does the gate stop blocking code writes.
3. **implement-task**: one task at a time, test first, small diff, stopping for you to review.
4. **review-diff**: before closing a task or the whole plan, an explicit review against spec/plan/constitution.

When **every** task in the plan is checked off, the gate blocks again: that plan has served its purpose and the next feature starts over at step 1. Approving a plan does not leave the repo open forever.

## Changing the strictness level

```json
// .claude/config/enforcement.json
{ "mode": "hard" }   // actually blocks (default)
{ "mode": "warn" }   // only warns, does not block
{ "mode": "off" }    // gate disabled
```

`enforcement.json`, `gate.sh` and `settings.json` are subject to the gate like any other code file, so enforcement does not get switched off in passing while doing something else. But be honest about how far that reaches: `PLAN.md` is the gate's key and it **has** to stay always writable, or the project would deadlock. Nothing technically stops an agent from writing itself an approved `PLAN.md` and unlocking on its own. The mechanism covers carelessness, not intent; what covers intent is you reading the plan before approving it.

If your project is documentation-heavy and you want markdown to keep passing, add the exemption list:

```json
{ "mode": "hard", "always_writable": ["*.md"] }
```

The default does not include a catch-all `*.md`. See `docs/enforcement.md` for the details.

## Limitations (read these before trusting this blindly)

This scaffold reduces the friction of skipping the process by accident or in a hurry, but it is not an impassable security barrier: the hook only covers `Write`/`Edit`/`NotebookEdit`, not arbitrary file writes through `Bash` (see `docs/enforcement.md`), and both the `Status: approved` marker and the task checkboxes are written by the same agent following an instruction, not something cryptographically verified -- a determined agent can write itself an approved plan from scratch, or drop a `.spec-gate-approved` marker into a change nobody reviewed. The real value is the structural pause and the habit of genuinely reviewing before approving, not in making vibe coding impossible.

## License

MIT -- see [LICENSE](LICENSE).

## References / inspiration

Methodology inspired by spec-driven development as implemented by [GitHub Spec Kit](https://github.com/github/spec-kit), [BMAD-METHOD](https://github.com/bmad-code-org/BMAD-METHOD) and the [Superpowers](https://github.com/obra/superpowers/) plugin for Claude Code -- a minimal version meant to be installed quickly into a new project.
