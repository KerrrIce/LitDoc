# Cloppy — job log

Maintained by the Claude supervisor (see `CLAUDE.md`). One entry per job, newest at the bottom.
Job list and acceptance criteria: `PLAN.md` §10 and §9.

| Job | Branch | Worker (agent id) | Started | Status | QC verdict / notes |
|---|---|---|---|---|---|
| J00 smoke test | `job/00-smoke` | 5d6f7df2 | 2026-10-12 | merged | pass, 1 round |
| J01 skeleton | `job/01-skeleton` | 7da7e797 | 2026-10-12 | merged | pass, 2 rounds (log not O_APPEND) |
| J02 PNG optimiser + watcher | `job/02-png` | 011ba217 | 2026-10-12 | running | |

<!-- Entry template, add below for each job:

## JNN — <name>
- Brief: <one line, or link to the prompt>
- Worker: pi/zai/glm-5.3 (max), agent <id>, worktree <path>
- Rounds: <n> (follow-ups: <what was wrong>)
- QC: build <ok/fail>; tests <commands + numbers>; side effects <none / list>; visual <ok / user checked>
- Merged: <commit> on <date>
-->

## Phase 0 — supervisor (2026-10-12)
- `git init -b main`, repo identity KerrrIce, `.gitignore` (`.DS_Store`, `build/`), docs committed as `f0d66f9`.
- Baselines for side-effect checks in `/tmp/cloppy-qc/` (Clop pipelines + defaults, `launchctl`, listings of
  the protected folders); check script `/tmp/cloppy-qc/side-effects.sh`.
- `pi --list-models glm`: newest is still `glm-5.3` (no 5.4).
- Paseo `create_workspace` worktree mode fails for this repo (daemon cached it as non-git before `git init`);
  workaround: manual `git worktree add` under `~/Customization/cloppy-worktrees/` + local workspace (see `CLAUDE.md`).

## J00 — smoke test
- Brief: write `pi`/`swiftc`/`pngquant`/`oxipng`/`gs` versions + an `AGENTS.md` quote into `SMOKE.md`, commit.
- Worker: pi/zai/glm-5.3 (max), agent 5d6f7df2, worktree `~/Customization/cloppy-worktrees/job-00-smoke`
- Rounds: 1. Took ~1 min. Pi starts fine through Paseo now (no `spawn pi ENOENT`), reads `AGENTS.md`, commits
  with the repo identity.
- QC: diff = `SMOKE.md` only; versions re-run by supervisor and identical (pi 0.87.1, Swift 6.4, pngquant 3.0.3,
  oxipng 10.2.1, gs 10.08.0); side effects none (`side-effects.sh` all OK).
- Merged: `028f45d` on 2026-10-12

## J01 — project skeleton
- Brief: `build.sh` (swiftc → ad-hoc signed `build/Cloppy.app`, LSUIElement), `Config` (launch args `--watch`,
  `--optimized-dir`, `--cache-dir`, `--log`, `--show-in-screenshots`, `--print-config`, `--help`), `Log`, clean
  SIGTERM/SIGINT shutdown.
- Worker: pi/zai/glm-5.3 (max), agent 7da7e797, worktree `~/Customization/cloppy-worktrees/job-01-skeleton`
- Rounds: 2. Follow-up: the log was opened without O_APPEND, so another writer's line was overwritten
  (reproduced: an external `echo >>` line lost its first half). Fixed with `open(O_WRONLY|O_APPEND|O_CREAT|O_CLOEXEC)`.
- QC (supervisor script `/tmp/cloppy-qc/J01/qc.sh`, run twice): build rc 0, no compiler warnings; Info.plist keys ok;
  `Identifier=com.lez.cloppy`, `Signature=adhoc`, `codesign --verify --strict` 0; `--print-config` prints defaults
  under /Users/lez and creates nothing; tilde/relative paths expanded, `--watch` realpath'd to /private/tmp;
  SIGTERM → exit 0 + `stopped (signal 15)`; SIGINT → `stopped (signal 2)`; `open -n -g` → `type="UIElement"`;
  errors: missing watch folder 66, unknown arg 64 (usage on stderr), missing value 64, `--help` 0; append test
  keeps the external line intact; nothing left running; side effects none.
- Merged: `19f1926` on 2026-10-12

