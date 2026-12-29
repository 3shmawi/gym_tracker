# Azm — documentation

Start with [`../CLAUDE.md`](../CLAUDE.md) (rules + stack), then:

- [Design](design.md) — Claude Design links, tokens → code, screen checklist
- [Getting started](getting_started.md) — run the app, env files
- [Backend](backend.md) — Supabase: setup, credentials, deploys, rules
- [Release & CI/CD](release.md) — how merging to `main` ships to the stores
- [Deep links](deep_links.md)
- [Security](security.md) — what is tested and how
- [Performance](performance.md) — scroll performance test, glass vs lite, numbers before/after
- [Decisions](decisions/) — why the stack looks the way it does; [gym accounts](decisions/gym_accounts.md) (accepted; backend and app built, captain tools and dashboard not yet); [push notifications](decisions/push_notifications.md) (accepted: Firebase Cloud Messaging only, Android, W8b); [videos outside the app](decisions/video_outside_app.md) (accepted: no PiP or background play, pause on leaving); [kit sync Nov 2026](decisions/kit_sync_2026_11.md) (what came in from the kit, what was left out)
- [Promo video](brand/promo_video/README.md) — the motion-graphics video of all features for gym owners and captains (source + build script)
- [Promo video v2](brand/promo_video_v2/README.md) — the new 152 s video with an Egyptian voice-over and its four vertical cuts
- [Build in public](social/journey_series.md) — the «من الصفر لحد النهارده» series: [timeline with sources](social/journey_timeline.md), episode plan and captions, renderer in `tool/journey_video/`
- [Designs](designs/) — approved specs for big features, reviewed with EGM
- [Online coaching](designs/online_coaching.md) (approved 2026-12-18; C1 done, C2 in progress, handoff: [handoff/online_coaching.md](handoff/online_coaching.md): a coach with clients and no gym; invite link, plans, weekly check-ins, messages, fees; phases C1–C4)
- [Owner console](designs/owner_console.md) (approved, being built: a private web app for the owner of Azm: passkey sign-in, every gym and coach, subscription states, deletion after non-renewal, usage counts)
- [Real-time updates](designs/realtime.md) (a "something changed" signal over Supabase Realtime; server part: migration 0052)
- **Next** (A and B approved 2026-12-25, health sync still a draft): [next features and how parallel sessions split them](handoff/next_features.md): [nutrition](designs/nutrition.md), [set effort](designs/set_effort.md), [health sync](designs/health_sync.md), [health data out of phone backups](designs/private_phone_data.md) (draft)
- [Cardio in the plan and the workout](designs/cardio_logging.md) (approved 2026-12-23; PRs 1-4: server, planning, logging and progress in the app behind `cardio`, the coach's web editor and member progress; migration 0067)
  ([getting started](getting_started.md) → "Design reviews")

## Features
- [App update gate](features/app_update.md)
- [Owner console](features/owner_console.md) (private web app for the owner of Azm, `console/`; PR 2: passkey sign-in server and alert emails; PR 3: the page, sign-in and Security; PR 4: the audit log screen; PR 5: gyms and coaches, private notes; PR 7: add a gym or coach, owner invites, acceptance of the terms)
- [Settings (language & theme)](features/settings.md)
- [Workout (plan, plan editor, next workout, weight suggestions, levels)](features/workout.md) (rep ranges spec: [designs/rep_ranges.md](designs/rep_ranges.md))
- [Splash and loading animation](features/splash_and_loading.md)
- [Join a gym by link or code](features/gym_join.md) (web page `/join/<code>` + the app's enter-code screen)
- [Gym accounts — backend](features/gym_accounts_backend.md) (tables, RLS, `redeem_invite`, QR cards)
- [Exercise library](features/exercise_library.md) (shared exercises, picker in the plan editor, exercise screen)
- [Exercise pictures](features/exercise_images.md) (drawings for the library, sources and licences, how to add one)
- [Exercise picture library](features/exercise_image_library.md) (all Everkinetic pictures on Cloudinary, searchable keywords in the database, upload workflow)
- [Gym-chosen exercise pictures](features/gym_exercise_images.md) (table, RLS, limits, the dashboard contract; app side next)
- [How-to videos](features/exercise_videos.md) (YouTube: link parser and shared vectors, library videos, the card and the player, privacy)
- [Captain web dashboard](features/dashboard.md) (`dashboard/`, own origin `azmm-dash.pages.dev`; D0: email-code sign-in, my gyms; D1: members, invite codes, QR cards, names from Excel; deploy, owner bootstrap)
- [Azm Desk](features/desk.md) (Windows front desk app: Tauri 2 shell of the dashboard, SQLite; N2a, N2b = renewals follow-up with WhatsApp (desk, then owner web lists), [spec](designs/renewals_followup.md); W0 = shell, W1a-1 = sync server, W1a-2 = local data and the sync client; spec: [designs/gym_desk.md](designs/gym_desk.md), decision: [decisions/gym_desk.md](decisions/gym_desk.md); signed releases and auto-update: [designs/desk_releases.md](designs/desk_releases.md))
- [Trainee dashboard data](features/trainee_dashboard_data.md) (SQL views the captain's dashboard will read; privacy)
- [Gym accounts — the app](features/gym_account_app.md) (first screen, scanner, join, switcher, profile, delete account, solo data import, gym logos, workouts back after a recovery code; specs: [designs/gym_logo.md](designs/gym_logo.md), [designs/gym_history_restore.md](designs/gym_history_restore.md))
- [Gym brand colours](features/gym_brand_colours.md) (a gym's members see the colour its owner chose; the contrast rule, the flag, how it reaches the phone)
- [Backup and restore of your training](features/backup.md) (the whole history on the phone, backing up to your account, restoring on a new phone; built in five steps)
- [Notes](features/notes.md) (quick notes and per-exercise notes, written offline first; spec: [designs/notes.md](designs/notes.md))
- [Body progress](features/body_progress.md) (weight, body fat, InBody, tape measurements and progress photos; shared with the gym only when the member agrees; server part, the phone's data layer + sync and the phone screens done, PRs 1–3 of 5; spec: [designs/body_progress.md](designs/body_progress.md)) Consent before upload: [designs/body_consent.md](designs/body_consent.md) (approved 2026-12-29).
- [Nutrition targets](features/nutrition.md) (daily targets from a coach or your own, one answer a day, shared with the coach only when the client agrees; server, migration 0068, and the app screens; flag `nutrition`, off)
- Azm Desk guides (Arabic): [install and set up (owner)](guides/desk_install_ar.md), [pilot checklist for the reception PC](guides/desk_pilot_checklist_ar.md)
- [Gym card](features/gym_card.md) (link the gym card with a desk code, show the barcode, check in at the door, local reminders; W6b; spec: [designs/gym_desk.md](designs/gym_desk.md) §6.14)
- [Move games](features/move_games.md) (camera rep games: on-device push-up counting, the diagnostic screen; spec: [designs/move_games.md](designs/move_games.md), plank: [designs/plank_hold.md](designs/plank_hold.md))
- [Member requests](features/member_requests.md) (members ask to renew by transfer or freeze from the app; the owner or the desk answers; D1a = server, desk, owner web; D1b = the app side, flag `gym_requests`; spec: [designs/member_requests.md](designs/member_requests.md))
- [Online coaching](features/online_coaching.md) (a coach with clients and no gym; C1, C2 and C3 (messages) built (migrations 0054, 0056–0058), see the status table there; spec: [designs/online_coaching.md](designs/online_coaching.md))
- [Announcements](features/announcements.md) (the owner writes news on the web, members read it in Profile → Gym news with an unread dot; W8a; spec: [designs/gym_announcements.md](designs/gym_announcements.md))
- [In-app guide (AI assistant)](features/in_app_guide.md) (PR 1 built behind the `in_app_guide` flag: searchable help + spotlight; next, an AI guide that answers in Arabic and English and opens the right screen; spec: [designs/in_app_guide.md](designs/in_app_guide.md), approved 2026-12-20)
