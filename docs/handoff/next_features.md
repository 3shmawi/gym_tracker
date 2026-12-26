# Next features: plan and parallel sessions

**Status (2026-12-25): A and B are approved and started, one session each.** C is
still a draft. Boards: [Azm nutrition and set effort](https://claude.ai/artifact/Qdq4q6HLu75TVHC2i5nxA7).
Nutrition is the next phase of online coaching, not a separate product.

| Track | Spec | First PR | Priority |
|---|---|---|---|
| A. Nutrition | [nutrition.md](../designs/nutrition.md) | N1a server | 1 |
| B. Set effort | [set_effort.md](../designs/set_effort.md) | E1 server | 2 |
| C. Health sync | [health_sync.md](../designs/health_sync.md) | H1 app | 3 |

**In-app coach payments (C4b) has no plan here.** It waits for the owner's answer
to Q9 in [online_coaching.md](../designs/online_coaching.md) and a fresh read of
the store payment rules.

## Before any track goes live
1. Legal review under law 151/2020: body photos, health data **and nutrition**.
2. A nutritionist confirms the 1,200 kcal floor.
3. Health data leaves the phone's iCloud / Android backup: built,
   [private_phone_data.md](../designs/private_phone_data.md). It merges **before
   N1b**.

Building behind a flag can start before these. Turning a flag on for others can't.

## Can sessions run in parallel? Yes, with these rules
**One session per track.** Each has its own branch from `main` and opens its own
small PRs. Inside track A, after N1a merges, app (N1b) and web (N1c) can also split
into two sessions, because they share only the server functions.

```
Session A   N1a server ─┬─ N1b app ─── N2b app
                        ├─ N1c web ─── N2c web
                        └─ N2a server
Session B   E1 server ──── E2 app ──── E3 app,  E4 web
Session C   (after the backup decision)  H1 ── H2 ── H3
```

Start with **A and B**. C starts when the backup question is answered and
someone can test on real phones.

### Where they collide
| Shared thing | Rule |
|---|---|
| Migration number (next is 0071) | Take the number just before merging, not at the start. Fetch `main`; if it is taken, rename yours and re-run pgTAP. Two sessions already collided at 0055 |
| `create or replace` of a shared function (`plan_problem`, `save_plan`, `submit_checkin`, `schedule_maintenance`) | Copy the newest version from `main` right before merging, or the other session's change is lost **with no git conflict**. Only B edits plan functions; only A edits check-in functions |
| `WorkoutDatabase.version` (4 today) | A adds tables, C adds columns. Second to merge takes the next number and tests both upgrades. Health data (nutrition) goes in `PrivateDatabase` (version 1 today), not `azm.db` |
| `app_en.arb` / `app_ar.arb`, `gen/` | Keep keys together under the track's prefix. On conflict keep both sides, then `flutter gen-l10n` |
| `feature_flags.dart`, `app_router.dart`, `dependencies.dart` | Add only; keep both sides |
| Home and Progress screens | A owns the home card, C the steps card. Regenerate goldens after merging `main` |
| Privacy page and store forms | A writes first; C adds after. One consent date change, not two |

### Each session
1. Reads `CLAUDE.md`, this page, then **only its own spec**.
2. Runs `./scripts/cloud_setup.sh`.
3. One PR at a time. Merges `main` into its branch before every push and re-runs
   the checks for what it touched.
4. Updates the table below in its own PR, so the others can see it.
5. Never edits another track's folder. Needs something there? Ask that session.

One session merges at a time: if another PR merges first, update from `main`
and wait for green again.

| Track | Working on | PR | Migration taken |
|---|---|---|---|
| A | N2c (coach's web: meals), the last part | #341 | 0068, 0070 |
| B | E4 (coach's web), the last part; E1 to E3 merged in #329, #334, #336 | | 0069 |
| C | not started: real phones first | | |

### Start message for a session
> Read CLAUDE.md, docs/handoff/next_features.md and docs/designs/<spec>.md. You
> are track <A/B/C>. Build only PR <N1a/E1/H1>, follow "Where they collide",
> then ship it and report.
