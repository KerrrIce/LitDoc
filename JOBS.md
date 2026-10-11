# Cloppy — job log

Maintained by the Claude supervisor (see `CLAUDE.md`). One entry per job, newest at the bottom.
Job list and acceptance criteria: `PLAN.md` §10 and §9.

| Job | Branch | Worker (agent id) | Started | Status | QC verdict / notes |
|---|---|---|---|---|---|
| J00 smoke test | `job/00-smoke` | 5d6f7df2 | 2026-10-12 | merged | pass, 1 round |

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

