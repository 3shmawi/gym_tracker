# Decision: Azm Desk is a Tauri 2 shell of the dashboard

Status: accepted (2026-12-09). Spec: [../designs/gym_desk.md](../designs/gym_desk.md) §6.1.

## Context
Gym owners want a front desk that works offline on a Windows PC: check members
in, take payments, keep a local record, sync when the internet is back. The
captain dashboard (`dashboard/`, Preact + TypeScript) already has the
language, design system, Supabase client and tests.

## Decision
Build the desk as the **same code** with a second build (`vite build --mode
desk`) wrapped by **Tauri 2**, with local data in **SQLite** through the
official SQL plugin. Windows only, NSIS installer.

## Alternatives
- **Flutter desktop** (reuse the app): a second UI for the same screens, no
  share of the dashboard's code or tests, and a Windows Flutter toolchain in CI.
- **PWA**: no reliable offline database or file access, no installer, and
  the browser can clear its storage.

## Consequences
- One front end, two shells; `VITE_SHELL` keeps their code apart and
  `check_dist.mjs` checks the markers.
- A Rust toolchain and crates to maintain: exact pins, `Cargo.lock` committed
  and scanned by OSV, Dependabot for `cargo`.
- A new, small attack surface: a strict CSP and a one-plugin capability file,
  pinned by `test/security/desk_test.dart`.
- Signing, auto-update and real config come in later phases (spec §6.12).
