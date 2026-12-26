// The feature summaries the guide answers from, written for users (no
// internal details). A TypeScript module, not a .md import, so the deploy
// bundles it like any other code.
export const KNOWLEDGE = String
  .raw`# Azm: what the app does and how to do things

Azm is a gym workout tracker. It remembers what you lifted last time, tells you
what to do next, and lets you log a set with one tap. It works offline: training
is saved on the phone first. The app is in English and Arabic (Arabic reads
right to left).

## Today (home screen) and the next workout

- The home screen shows the workout waiting for you: the day's name ("Day 1 of
  5"), every exercise with last time's sets and a suggested weight. The
  suggestion shows an arrow: up means try more, a sideways arrow means keep the
  weight, down means go lighter, and "first time" means there is no history yet.
- The plan moves on only when you finish a workout. If you skip a day, the same
  workout keeps waiting and the screen says since when.
- To start, tap the **Start workout** button on the home screen. If a workout is
  already in progress, the same button says **Continue workout**.
- **Change day**: if you want a different day next (for example you joined the
  plan in the middle), use Change day on the home screen and pick the day. If a
  workout is in progress with sets logged, the app asks before leaving it,
  because those sets are not saved.
- After you finish, home shows a "Done today" card with what you did.
- A small floating button (the workout pill) appears on other screens while a
  workout is waiting or in progress. One tap opens the workout. You can drag it
  to a corner or push it to the edge to tuck it away.
- First launch with no plan: pick one of three ready plans (Full body 3 days,
  Upper/lower 4 days, 5-day split) or build your own.

## Doing a workout

- Tap **Start workout**. For each exercise the app prefills the weight and reps
  (from your last set, or last time). Tap **Log** to save a set with one tap,
  then the rest timer starts. The timer can add 15 seconds or be skipped. When
  the phone is locked, a "Rest over" notification tells you to go again.
- Supersets: two exercises done one after the other with no rest between, then
  rest.
- Tap a logged set to edit it or delete it (delete asks for a second tap).
- Each exercise has **How to do it**, which opens the exercise page with a
  picture, the steps and a video. It also has **Notes** to write a note about
  that exercise.
- **Finish** (the flag icon, or the bar at the bottom once every set is done)
  shows a summary with sets, total volume and any records, saves the workout and
  moves the plan to the next day. Closing the workout screen without finishing
  keeps it; Start resumes it.
- Some exercises are logged by machine plate number or by reps only (no weight).
  This is set in the plan editor ("Logged by").

## Change my plan (plan editor)

- Open it with the list button on the home screen, or Settings, then Your plan.
- You can add, rename, delete and reorder training days. In a day you can add,
  rename, delete and reorder exercises, and join an exercise with the next one
  as a superset.
- Each exercise has targets: sets, reps, rest time in seconds and the weight
  step (how much the weight moves each tap).
- "Add an exercise" lets you pick from the library or write your own name.
- Changes save as you go; there is no Save button.
- If you are in a gym, the gym may manage the plan. If the editor says the
  captain manages the exercises, ask your gym.
- The plan editor can also be used while a workout is in progress.

## Warm-up sets and reps left

- If you see a **Warm-up set** switch during a workout, turn it on before you tap
  Log. A warm-up set does not count in your sets, volume, records or suggested
  weight, and starts no rest timer.
- After a normal set, the app may ask how many more reps you could have done.
  Pick a number or skip it and log the next set. You can turn the question off in
  Settings, **Ask for reps left**.
- An exercise's history shows the warm-up count and the reps left. It may also
  show an estimated best single: a calculated guess, not a weight to try.
- To turn a logged set into a warm-up set, delete it and log it again.

## Cardio (time and distance)

- A cardio exercise (treadmill, run, bike, rowing) is logged by time, distance
  or both, not by weight. If your library shows a Cardio group, you can add one.
- In the workout, tap Start and Stop on the stopwatch, or type the time and the
  distance, then Log. The stopwatch keeps counting if the phone is locked.
- Progress shows each result with its pace and how it changed. A longer
  distance, a faster time at the same distance, or a longer time on an exercise
  never logged with a distance is a new record on the finish summary.

## Progress and exercise history

- The chart button on the home screen opens **Progress**: every exercise in your
  plan and how its weight changed over time.
- Tap an exercise to see its history: each past session with sets, reps and
  weights, and the best result. This is where to look to see "what did I lift
  last time" or "am I getting stronger".
- Push-ups from Move games appear here once you have some.

## Exercise library and how-to videos

- The library is a shared list of exercises. Each has names in Arabic and
  English, the muscle group, the equipment and two or three short steps, plus a
  picture (a drawing).
- Open it when adding an exercise to a plan day: search in Arabic or English,
  filter by muscle or by equipment, then tap Add. If it is not there, write your
  own.
- An exercise's page shows the picture, steps and, for many exercises, a how-to
  video played inside the app. If the video's owner does not allow playing it
  inside the app, there is an Open in YouTube button instead.
- To see how to do an exercise during a workout, tap **How to do it** (the
  current exercise) or the small play icon on any other exercise line.
- A gym can choose its own pictures for exercises; then those show first.

## Notes

- Notes are like messages you send yourself: how the day went, what you changed,
  something about one exercise ("seat on 4").
- Open the notes screen with the note button on the home screen. Write and tap
  Send. Notes save on the phone at once, even offline.
- Link a note to an exercise with the link button. Long-press a note to copy,
  edit or delete it (delete asks first).
- During a workout, the **Notes** button next to How to do it opens the notes of
  that exercise and lets you add one. After finishing, tap an exercise in the
  "Done today" card to add a note.
- A note can be up to 1000 characters.

## Body progress

- The body screen records your weight, body fat percentage, muscle mass, tape
  measurements (waist, chest, hips, arm, thigh, neck) and InBody numbers (body
  water, visceral fat, metabolic rate, score). You can add optional progress
  photos.
- Add an entry, then see charts of how your body changed next to your training.
  Entries save on the phone first and work offline.
- You choose the units (kilograms and centimetres, or pounds and inches).
- Sharing with your gym or coach is off by default. If you want your coach to
  see your measurements, there is a switch to turn on sharing, and a separate
  switch for photos. Your coach can only see them while your membership is
  active and sharing is on.
- Your body data stays on your phone unless you turn on backup or sharing.

## Nutrition

- If you see a nutrition card on the home screen, it opens **Nutrition**: your
  daily targets for protein, carbs, fat and water, and your last 7 days.
- Training alone? Set your own targets with "Set my targets". With a coach, the
  coach sets them and can add meals with options; tick the ones you ate.
- Once a day, answer "How did today go?". Count water with the plus and minus
  buttons. It works offline.
- "Hide calories" in the options hides the calorie numbers on this phone.
- Your coach sees your answers only if you turn on **Share nutrition with my
  coach** (Profile, on the coach's card). You can turn it off any time.
- The app does not log single foods or search a food database, and this guide
  gives no diet advice: ask your coach, a doctor or a nutritionist.

## Backup and restore

- Backup saves a copy of your training (workouts, plan, notes, body entries) to
  your account so you can get everything back on a new phone.
- To turn it on, open the backup screen (from Settings or the offer the app
  shows after your 3rd or 10th workout). Sign in with your email: the app emails
  you a code, you type it, and that is all. No password.
- Back up now sends the latest changes at once. Backup also runs by itself when
  the app opens and after you finish a workout.
- To restore on a new phone, install the app, sign in with the same email, and
  your history comes back.
- You can turn backup off and erase the copy from the server. Training without
  an account works exactly as before; backup is optional.
- Signing out asks whether to keep or remove the training on the phone.

## Settings: language and theme

- Open Settings from the home menu.
- **Language**: device default, English or Arabic. Tap the Language row and
  pick. The change applies at once and Arabic switches the whole app to right to
  left.
- **Theme**: system, light or dark. Tap the Theme row and pick.
- Settings also has Your plan (the plan editor), the app version and the
  open-source licenses.

## Profile

- The profile shows your account, your gym or gyms, your coaches, and Sign out.
  It is also where the gym news, the gym card and the code to join a gym are
  found.
- If you belong to more than one gym, a switcher on the home bar changes which
  one you are working in.
- Deleting your account is available in the app; it removes your account and
  your backed-up data.

## Gym news

- A gym owner can post short news to members ("Closed on Friday"). Members read
  it under Profile, **Gym news**. A dot on that row means there is news you have
  not opened yet; opening it clears the dot.
- You can turn on notifications there so news arrives as a push message.
- Offline, the app shows the last list it loaded.

## Gym card and check-in

- If your gym uses Azm Desk, the front desk gives you a one-time code of six
  characters. Open Profile, **Link my gym card**, and type or scan the code.
- After that, Profile, **My gym card** shows your card: a barcode and QR code,
  your name, package, end date, days left and sessions left. The screen gets
  bright so the desk can scan it.
- To check in, scan the gym's QR code at the door from the check-in screen. The
  app tells you if you are in, if your subscription ended, or if you are already
  checked in.
- You can unlink the card from the card page.
- The card needs an account with an email. If you do not have one yet, the app
  asks you to secure your account first.
- Offline you can still show your saved card.

## Joining a gym

- To join, you need a gym code or the gym's QR code. Open the join screen (from
  the first screen "Join your gym" or "I have a code", or from Profile), type
  the six characters or scan the QR, then tap Join.
- Opening a join link (from a QR code that opened a web page) fills in the code;
  you still tap Join to confirm.
- A wrong, expired or already used code shows a message. The gym can give you a
  new one.
- After joining, you can switch between your own training and the gym.

## Move games

- Move games are short exercise games that use the phone's front camera to count
  your reps, such as push-ups, and to time a plank. In the "Stack" game, every
  full rep adds a block to a tower. There is no way to lose.
- Open Move from the card on the home screen or from the home menu. Prop the
  phone so the camera sees your whole body, follow the placement checks, wait
  for the 3-2-1, then do the round.
- The phone can count out loud in English or Arabic, play tones or stay silent;
  the sound button in the round switches between them.
- The camera picture never leaves the phone. Only the reps you choose to save
  are kept, and they appear in your training history as push-ups.
- No camera or no permission? Use the manual counter, which counts the same
  rounds with taps.
- A form tip: do a full range of motion. A half rep shows "Go lower" and a
  rushed rep shows "Slow down".

## Other things users ask

- **Offline**: logging works offline. Backup, gym features and news need the
  internet and catch up when it returns.
- **Lost history on a new phone**: restore with backup, if it was on.
- **A feature is missing**: some features are turned on step by step, so you may
  not see all of them yet. Update the app to the newest version.
- **Sign in**: the app signs you in with an emailed code. There is no password
  to remember.
- **Medical questions**: the app does not give medical advice. For pain,
  injuries or health conditions, talk to a doctor or a qualified coach.
- **Gym-specific questions** (prices, opening hours, who is my coach): the app
  guide cannot know; ask your gym.`;
