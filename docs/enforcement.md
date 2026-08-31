# How the enforcement works

## The technical gate

`.claude/settings.json` registers a `PreToolUse` hook that intercepts the `Write`, `Edit` and `NotebookEdit` tools before they run, and passes the event JSON to `.claude/hooks/gate.sh` on stdin.

The script:

1. **In a single `python3` spawn**, extracts the file path from the event (`Write`/`Edit` carry it in `tool_input.file_path`, `NotebookEdit` in `tool_input.notebook_path`), reads the mode and `always_writable` from `.claude/config/enforcement.json`, and normalizes both `CLAUDE_PROJECT_DIR` and the event path to real paths -- resolving symlinks -- to compute `REL`, the project-relative path.
2. If any of that fails, it **fails closed** (blocks in `hard` mode) with a message naming the concrete cause. See "When the gate cannot decide" below.
3. In `off` mode it exits immediately.
4. Detects and loads the **adapter** for the project's format (see below).
5. Lets the adapter's **non-configurable core** through: under `native`, the root `specs/` and any `SPEC.md`, `PLAN.md` or `CONSTITUTION.md`; under `openspec`, the whole `openspec/` tree. They are the mechanism for unblocking everything else, so no configuration may leave them on the blocked side.
6. Lets through whatever matches the **configurable exemptions** (see `always_writable` below).
7. Blocks any path falling **outside the project**.
8. Otherwise, asks the adapter for a verdict on the unit of work: `allow`, or `block:<code>` with the message.
9. If blocked: in `hard` mode it blocks the tool call (exit code 2, which Claude Code treats as a blocking error); in `warn` it lets it through but warns on stderr; in `off` it does nothing.

## Adapters: the format is not the gate's business

`gate.sh` knows nothing about `PLAN.md`, or about `openspec/changes/`. It asks an adapter in `.claude/adapters/`, which answers two questions:

- `adapter_core_paths` -- which glob patterns must always be writable in this format. This is what prevents a deadlock: without a way to write the approval artifacts, nothing could ever unblock the gate.
- `adapter_status` -- `allow`, or `block:<code>` plus a message in that format's vocabulary. Codes: `no-unit` (nothing approved), `no-tasks` (approved but no checkboxes), `all-done` (approved and finished).

Adapters are **sourced**, not executed. Running one as a subcommand would fork bash twice on every `Write`; sourcing costs nothing, and the functions publish their answer in a shell variable rather than on stdout so that reading it does not fork a subshell either. Each adapter still ends with a dispatch block, so `adapters/native.sh status <dir>` works from a terminal -- that is what `explain` and the test suites use.

### Detection

| project shape | adapter | why |
|---|---|---|
| `adapter` key in `enforcement.json` | whatever it names | explicit wins over everything |
| `openspec/` exists | `openspec` | |
| `PLAN.md` exists | `native` | |
| both exist | `openspec`, announced on stderr | a project carrying both is far more often an OpenSpec project with a stray plan than the reverse |
| neither | `native` | |

Every block message ends with `Active adapter: <name> (<reason>)`, so nobody has to know adapters exist until something blocks -- and when it does, the message says which format judged them and why it was picked.

### A broken adapter blocks

An adapter that is missing, fails to load, or does not define both functions results in a block naming the adapter and the file. Failing open would silently disable the gate for whoever has a broken installation -- exactly the person least likely to notice. The same applies to an adapter that answers something other than `allow` or `block:<code>`.

### `gate.sh explain`

```bash
.claude/hooks/gate.sh explain
```

Prints the detected adapter and the reason, every unit of work with its state, and what concretely is missing to unblock writes. It never reads stdin, never writes anything, and always exits 0 -- including when no format is detected, and when the adapter itself is broken, which is exactly when someone reaches for it.

## An approved plan is not a blank cheque

Under the native adapter, the gate requires `PLAN.md` to have **unchecked** tasks. Once they are all `[x]`, that plan has served its purpose and stops enabling writes: the next feature needs its own spec and its own plan. The OpenSpec adapter applies the same rule per change, and additionally ignores anything under `openspec/changes/archive/`.

That is what keeps approving a plan once from leaving the repo open forever. The three block messages are deliberately different, so you can tell which of the three cases you are in:

- there is no approved `PLAN.md` -> run `spec-first` and then `plan-from-spec`;
- the plan is approved but **every** task is done -> start again with `spec-first`;
- the plan is approved but **has no task in checkbox format** -> the plan is malformed, regenerate it against `templates/PLAN.md.tmpl`.

A checkbox is detected as any line starting (indented or not) with `- [ ]`. `- [x]` and `- [X]` count as done.

## Everything is evaluated relative to the project

Every path is compared against `CLAUDE_PROJECT_DIR` after resolving symlinks on both sides (on macOS `/tmp` is a symlink to `/private/tmp`: unresolved, the same directory named two different ways would look like two different projects).

That yields `REL`, the project-relative path, and the rules apply like this:

| | evaluated against |
|---|---|
| Non-configurable core | **`REL` only** |
| `always_writable` and the embedded default | `REL` **or** the absolute path |

The asymmetry is deliberate. The core is the part no configuration may weaken, so it gets strict anchoring: without it, a pattern like `*/specs/*` would exempt any path on the filesystem containing `/specs/` -- including a `src/specs/` that in many projects is code, and any file outside the repo. The configurable list, by contrast, is the user's decision about their own project, and accepting absolute patterns there is the only way to exempt an outside path.

Within the core there is one more distinction: the **root** `specs/` goes in whole, because it is this scaffold's convention. Deeper down, only the documents count, by name (`SPEC.md`, `PLAN.md`, `CONSTITUTION.md`). The reason is that a nested `*/specs/*` cannot tell a subproject's `specs/` in a monorepo from a `src/specs/` that is code: given the choice, it prefers not to exempt code.

### Paths outside the project

A `Write` to a path that does not fall under the project is blocked in `hard` mode, with its own message naming that cause. The plan authorizes work inside this repo, not anywhere on the filesystem: not even an approved plan with pending tasks enables writing to `/etc` or to `~`.

If such a write is intentional, the explicit escape hatch is an absolute pattern in `always_writable`:

```json
{ "mode": "hard", "always_writable": ["/Users/you/.config/something/*"] }
```

## When the gate cannot decide

The gate fails closed, but it **says why**. Four otherwise indistinguishable situations would share the "no approved PLAN.md" message, which sends you to run `spec-first` when no spec is going to fix the problem:

| situation | what it says |
|---|---|
| `python3` is not on `PATH` | that `python3` is missing, and that this is not a spec problem |
| `python3` is there but failed | to check `enforcement.json` and the hook's stdin |
| the event does not parse as JSON | that the event did not parse |
| the event carries neither `file_path` nor `notebook_path` | that there is no path to evaluate |
| the path contains a newline | to rename the file |

When `python3` is missing, the mode is still read through a `grep` fallback. A project configured as `off` or `warn` keeps honouring that configuration: a broken `PATH` should not block someone who turned the gate off on purpose.

## The gate protects itself (as far as it can)

`.claude/config/enforcement.json`, `.claude/hooks/gate.sh`, `.claude/adapters/*.sh` and `.claude/settings.json` are **not** exempt: they stay subject to the gate like any other code file. `.claude/skills/*` are exempt, because they are documentation of the process and not the mechanism that enforces it.

**How far that protection reaches, precisely:** `PLAN.md` is the gate's key and it is in the always-writable core -- it has to be, or the project would deadlock. Nothing technically stops an agent from writing a `PLAN.md` with `Status: approved` and a pending task and unlocking on its own, without you ever reading it.

So what this mechanism covers is **carelessness**: enforcement being switched off in passing while doing something else, or a task touching `gate.sh` without anyone noticing in the diff. What it does **not** cover is an agent that decides to unlock itself on purpose. There is no technical barrier for that here; there is human review before approving.

The practical consequence stands: **turning the gate off should be your action**, editing `enforcement.json` by hand outside the agent (or inside an approved plan that has that explicit task). Making it cost a conscious gesture is the point.

## Configurable exemptions: `always_writable`

Beyond the core, `enforcement.json` accepts an optional list of glob patterns the gate always lets through:

```json
{
  "mode": "hard",
  "always_writable": ["*.md", "*/fixtures/*", "src/*.go"]
}
```

- If the key is **absent** (or is not a list), the default embedded in `gate.sh` is used: `README.md`, `CLAUDE.md`, `docs/*.md` and `.claude/skills/*`.
- A custom list **replaces** the default, it does not extend it. If you set `["*.txt"]`, `README.md` becomes gated.
- The default **does not include a catch-all `*.md`**: in a documentation project that would leave the gate covering almost nothing. If you want it anyway, add `"*.md"` explicitly.
- Patterns can be **project-relative** (`src/*.go`) or **absolute** (`/etc/*`). Both are tested; the absolute form is the only way to exempt something outside the project.
- The core always passes, even with an empty list. Without that, a badly built `always_writable` would deadlock the project: you could not even edit the `PLAN.md` that unlocks the gate.

## Changing the mode

Edit `.claude/config/enforcement.json`:

```json
{ "mode": "warn" }
```

`hard` blocks, `warn` warns on stderr but lets through, `off` disables the gate entirely.

## Budget: a single `python3` spawn

The gate runs on **every** `Write`/`Edit`/`NotebookEdit`, so its latency is paid on every tool call the agent makes. A `python3` spawn dominates that cost, so the declared budget is exactly one: a single invocation parses the event, reads the configuration and normalizes the paths.

For reference, on macOS arm64 with Python 3.13, a `python3` spawn costs roughly 19 ms and the whole gate lands in the 25-35 ms range depending on machine load.

Absolute numbers move enough between runs that they are useless for spotting a regression. What is worth measuring is the *delta*, back to back in the same session: the adapter interface was measured at **33.8 ms before and 34.4 ms after** over 20 invocations of the same blocked path. Sourcing an adapter and reading its answer out of a shell variable costs well under a millisecond, which is the entire reason the interface is built that way rather than as two executed subcommands.

`tests/gate_test.sh` verifies it with a fake `python3` ahead on `PATH` that records every invocation and delegates to the real one. If the gate ever splits back into several calls, that case fails.

## Installing and reinstalling

`install.sh` is meant to be run more than once against the same destination: reinstalling is how the gate gets updated.

- `.claude/hooks/` and `.claude/adapters/` are **always overwritten**: they are the mechanism, and holding an old version makes no sense. An outdated adapter is worse than none -- the gate would keep asking it about a format it no longer parses correctly.
- `.claude/config/`, `.claude/skills/`, `templates/` and `docs/` are **never overwritten**: they are user state. Updating the gate does not revert your enforcement mode or delete a skill of your own.
- `.claude/settings.json` and `CLAUDE.md` are not overwritten either; if `settings.json` already exists, the hook block is printed for you to merge by hand.
- At the end, preserved files that **differ** from the scaffold are listed, so you know a newer version exists that you are not receiving.

## Tests

```bash
bash tests/run.sh            # every suite
bash tests/gate_test.sh      # the gate and the native adapter
bash tests/openspec_test.sh  # the OpenSpec adapter
bash tests/install_test.sh   # the installer
```

The suites build temporary projects and feed `PreToolUse` event JSON to `gate.sh` on stdin, asserting exit codes and messages. `GATE_SH=/path/to/another/gate.sh` points the suite at a different script, which is how you verify the tests really detect a broken gate (try it with a script that always exits 0: several cases have to fail).

## Honest limitations

- The gate only intercepts `Write`, `Edit` and `NotebookEdit`. A `Bash` call that writes files directly (heredocs, `sed -i`, `tee`) does not go through this script. `CLAUDE.md` instructs the agent not to use Bash to route around the process, but that depends on the model following the instruction. If you want to close that path too, you can add a hook with `matcher: "Bash"` and a heuristic over the command -- it is not included because it produces false positives on legitimate commands and is better tuned against a real project before enabling it in `hard`.
- Marking `Status: approved`, ticking checkboxes in `PLAN.md`, and writing a `.spec-gate-approved` marker are all still things the agent does following an instruction, not cryptographic signatures. A determined agent can check off tasks it did not do, write itself an approved plan from scratch, or drop a marker into a change nobody reviewed. The point of the enforcement is the structural pause plus the discipline of reviewing before approving, not technical impossibility.
- The hook runs per project: if you install the scaffold into several repos, each has its own independent `enforcement.json`.
