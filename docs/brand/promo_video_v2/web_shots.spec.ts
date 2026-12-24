import { appendFileSync, readFileSync } from 'node:fs';
import type { Locator, Page } from '@playwright/test';
import { DeskFake, dk, expect, openDesk, OWNER_PIN, signInReady, test, type Seed } from '../../../../../dashboard/e2e/fixtures/desk';
import { msg } from '../../../../../dashboard/e2e/fixtures/helpers';
import { ADD_PATH, chooseFile, memberPath, open as openWeb, xlsx, type OpenOptions } from '../../../../../dashboard/e2e/fixtures/members';
import { GYM_A, seedReport, seedWeeklySummary, type FakeMember, type FakePlan } from '../../../../../dashboard/e2e/fixtures/supabase';

const t = (key: Parameters<typeof msg>[1], v?: Record<string, string | number>) => msg('ar', key, v);
const d = (key: Parameters<typeof dk>[1], v?: Record<string, string | number>) => dk('ar', key, v);
const DAY = 86_400_000;
const iso = (ago: number) => new Date(Date.now() - ago).toISOString();
const id = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const IMG = `${import.meta.dirname}/../img`;
const G = `/g/${GYM_A.id}`;
const NAMES = ['كريم عادل', 'منى فؤاد', 'ياسين علاء', 'هنا سامح', 'عمر نبيل', 'ليلى حسن', 'مازن شريف', 'سلمى طارق', 'يوسف خالد', 'نور إيهاب', 'زياد ماهر', 'فريدة أمين', 'آدم سمير'];
const [KARIM, MONA, YASSIN] = NAMES as [string, string, string];
const person = (n: number, name: string, over: Partial<FakeMember> = {}): FakeMember => ({
  id: id(n), gym_id: GYM_A.id, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false,
  joined_at: iso(60 * DAY), ended_at: null, created_at: iso(61 * DAY), contact_phone: null, shares_solo: false, last_workout_at: iso(n * 9 * 3_600_000), has_plan: true, ...over,
});
const crew = (n = 6) => [person(1, 'كابتن سارة', { role: 'owner', can_edit_plan: true }), ...NAMES.slice(0, n).map((x, i) => person(i + 2, x))];
const ex = (key: string, ar: string, en: string, over: Record<string, unknown> = {}) => ({ id: key, name: { ar, en }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, ...over });
const RUN = ex('outdoor_run', 'جري في الشارع', 'Outdoor run', { sets: 1, reps: 1, rest: 60, unit: 'cardio', secs: 1800, meters: 5000 });
const body = (run = true) => ({ days: [
  { id: 'day-1', name: { ar: 'بنش وضهر', en: 'Chest & Back' }, exercises: [ex('wide_lat_pulldown', 'سحب عالي واسع', 'Wide Lat Pulldown'), ...(run ? [RUN] : []), ex('flat_db_press', 'دفع دمبل مستوي', 'Flat Dumbbell Press'), ex('pec_deck', 'فراشة', 'Pec Deck')] },
  { id: 'day-2', name: { ar: 'كتف ودراع', en: 'Shoulders & Arms' }, exercises: [ex('db_shoulder_press', 'دفع دمبل جانبي كتف', 'Dumbbell Shoulder Press')] },
  { id: 'day-3', name: { ar: 'رجل', en: 'Legs' }, exercises: [ex('leg_press', 'دفع رجل', 'Leg Press')] },
  { id: 'day-4', name: { ar: 'كارديو', en: 'Cardio' }, exercises: [RUN] },
] });
const plan = (over: Partial<FakePlan> = {}, run = true): FakePlan => ({ body: body(run), version: 3, updated_by: id(1), updated_at: iso(5 * DAY), ...over });
const COACH = [{ ...GYM_A, name: 'مساحة سارة', role: 'owner' as const, kind: 'coach' as const }];
const GYM = [{ ...GYM_A, role: 'owner' as const }];

/** Words of the shared fixtures that would show in English: data only, never the interface. */
const DATA: [RegExp, string][] = [[/Iron Gym/g, 'Power Gym'], [/Plan [0-9a-f]{6}/g, 'شهري'], [/\bOwner\b/g, 'كابتن عمر'], [/^Ana$/g, 'هنا'], [/Reception PC/g, 'جهاز الاستقبال'], [/^O$/g, 'ع']];
async function shot(page: Page, name: string, rects: Record<string, Locator> = {}) {
  await page.evaluate(() => document.fonts.ready);
  await page.waitForTimeout(350);
  await page.evaluate((list) => {
    const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    while (w.nextNode()) { let s = w.currentNode.nodeValue ?? ''; for (const [re, flags, to] of list) s = s.replace(new RegExp(re, flags), to); if (s !== w.currentNode.nodeValue) w.currentNode.nodeValue = s; }
  }, DATA.map(([re, to]) => [re.source, re.flags, to] as const));
  await page.addStyleTag({ content: 'footer{visibility:hidden!important}' }).catch(() => undefined);
  const boxes: Record<string, unknown> = {};
  for (const [k, l] of Object.entries(rects)) boxes[k] = await l.first().boundingBox({ timeout: 2000 }).catch(() => null);
  await page.screenshot({ path: `${IMG}/web/${name}.jpg`, type: 'jpeg', quality: 92, animations: 'disabled', caret: 'hide' });
  appendFileSync(`${IMG}/web/rects.jsonl`, `${JSON.stringify({ name, size: page.viewportSize(), boxes })}\n`);
}
const web = async (page: Page, o: OpenOptions) => { await page.setViewportSize({ width: 1240, height: 740 }); return openWeb(page, { lang: 'ar', theme: 'dark', invites: [], ...o }); };
const top = (page: Page, l: Locator, gap = 90) => l.first().evaluate((e, g) => { window.scrollTo(0, e.getBoundingClientRect().top + window.scrollY - g); }, gap).then(() => page.waitForTimeout(100));

const week = (back = 0) => { const n = new Date(); return new Date(Date.UTC(n.getUTCFullYear(), n.getUTCMonth(), n.getUTCDate() - ((n.getUTCDay() + 1) % 7) - back * 7)).toISOString().slice(0, 10); };
const checkin = (n: number, who: number) => ({
  id: id(200 + n), gym_id: GYM_A.id, membership_id: id(who), person_id: 'dddddddd-0000-4000-8000-000000000001', week_start: week(), submitted_at: iso(3_600_000 * n), mood: 4, energy: 4, sleep: 3, hunger: 2, adherence: 90,
  notes: 'أسبوع حلو، بس النوم كان قليل.', body: { v: 1, measured_at: iso(DAY), weight_kg: 81, waist_cm: 88 }, photo_ids: [1, 2].map((p) => `eeeeeeee-0000-4000-8000-${String(p).padStart(12, '0')}`), coach_reply: null, replied_at: null, seen_by_coach_at: null,
});
const sessions = [1, 2, 4].map((n) => ({ session_id: `c0000000-0000-4000-8000-00000000000${String(n)}`, day_id: `day-${String(n)}`, finished_at: iso(n * 0.8 * DAY), duration_seconds: 3000, sets_done: 12, sets_logged: 12, planned_sets: 12, skipped_exercise_ids: [] }));
const weeks = [78, 71, 64, 57, 50, 43, 36, 29, 22, 15, 8, 1];
const progress = {
  summary: { level: 'intermediate', best_level: 'intermediate', streak_weeks: 9, comeback: false, weeks_to_next: 3, workouts_total: 41, first_workout_at: iso(80 * DAY), last_workout_at: iso(DAY) },
  sessions: weeks.flatMap((w, i) => [0, 2, ...(i % 3 ? [4] : [])].map((x, k) => ({ session_id: `c0000000-0000-4000-8000-${String(100 + i * 4 + k).padStart(12, '0')}`, day_id: `day-${String(k + 1)}`, finished_at: iso((w + x) * DAY), duration_seconds: 3000 + i * 40, sets_done: 20, sets_logged: 21, planned_sets: 21, skipped_exercise_ids: [] }))),
  points: weeks.flatMap((w, i) => { const s = `c0000000-0000-4000-8000-${String(100 + i * 4).padStart(12, '0')}`; return [
    { session_id: s, exercise_id: 'wide_lat_pulldown', finished_at: iso(w * DAY), top_weight: [40, 40, 42.5, 42.5, 45, 45, 47.5, 47.5, 47.5, 50, 50, 52.5][i], reps_at_top: 12, is_record: [2, 4, 6, 9, 11].includes(i) },
    { session_id: s, exercise_id: 'outdoor_run', finished_at: iso(w * DAY), top_weight: 0, reps_at_top: 1, is_record: false, cardio_secs: 2010 - i * 21, cardio_meters: i < 5 ? 4000 : 5000, is_cardio: true, sets_done: 1 },
  ]; }),
};

test.describe('coach', () => {
  test('clients', async ({ page }) => {
    await web(page, { gyms: COACH, members: crew(5), path: `${G}/members`, coaching: { requests: [{ id: id(101), gym_id: GYM_A.id, display_name: KARIM, created_at: iso(600_000) }] } });
    await page.getByTestId('coach-link-make').click();
    await expect(page.getByTestId('coach-link-url')).toBeVisible();
    await shot(page, 'c_link', { url: page.getByTestId('coach-link-url'), card: page.getByTestId('coach-link-card'), req: page.getByTestId('coach-requests'), accept: page.getByTestId('coach-req-accept') });
    await page.getByTestId('coach-req-accept').click();
    await expect(page.getByTestId('coach-ok')).toBeVisible();
    await shot(page, 'c_accepted', { ok: page.getByTestId('coach-ok') });
  });
  test('plan', async ({ page }) => {
    await web(page, { gyms: COACH, members: crew(5), path: `${memberPath(id(2))}/plan`, plans: { [id(2)]: plan() } });
    const name = 'سحب عالي واسع';
    await page.getByRole('button', { name: t('coach.addFor', { name }) }).click();
    const w = page.getByLabel(t('coach.weightFor', { name })), n = page.getByLabel(t('coach.noteFor', { name }));
    const run = page.getByLabel(t('cardio.timeFor', { name: 'جري في الشارع' }), { exact: true });
    await top(page, page.getByLabel(t('plan.setsFor', { name })), 150);
    await shot(page, 'c_plan0', { w, n, run });
    await w.fill('80'); await n.fill('افتح ركبك لبره واقف ثانية تحت'); await n.blur(); await top(page, page.getByLabel(t('plan.setsFor', { name })), 150);
    await shot(page, 'c_plan1', { w, n, run, save: page.getByRole('button', { name: t('plan.save') }) });
  });
  test('week and check-in', async ({ page }) => {
    await web(page, { gyms: COACH, members: crew(6).map((m, i) => (i > 4 ? { ...m, last_workout_at: iso(12 * DAY) } : m)), path: `${G}/week`, plans: { [id(2)]: plan() }, progress: { [id(2)]: { ...progress, sessions } }, coaching: { checkins: [checkin(1, 2), checkin(2, 3), checkin(3, 4)], states: { [id(7)]: 'missed' } } });
    await page.route('**/object/sign/body-photos/**', (r) => (r.request().method() === 'GET' ? r.fulfill({ contentType: 'image/jpeg', body: readFileSync(`${IMG}/pose.jpg`) }) : r.fallback()));
    await page.getByTestId('coach-checkin-row').first().waitFor(); await top(page, page.getByRole('heading', { name: /المتابعات/ }), 90);
    await shot(page, 'c_week', { missed: page.getByTestId('coach-missed-row'), rows: page.getByTestId('coach-checkin-row') });
    await page.goto(`${memberPath(id(2))}/checkins/${week()}`);
    const card = page.getByTestId('checkin').first();
    await card.getByTestId('checkin-photo').nth(1).locator('img').waitFor();
    await top(page, card);
    await shot(page, 'c_checkin', { adh: card.getByTestId('checkin-adherence'), photos: card.getByTestId('checkin-photos'), logged: card.getByText(/سجّل \d/) });
    const input = card.getByTestId('checkin-reply-input');
    await input.fill('شغل ممتاز يا كريم. نام بدري الأسبوع ده.');
    await top(page, input, 420);
    await shot(page, 'c_reply', { input, save: card.getByTestId('checkin-reply-save') });
    await card.getByTestId('checkin-reply-save').click(); await card.getByTestId('checkin-reply-text').waitFor();
    await shot(page, 'c_replied', { text: card.getByTestId('checkin-reply-text') });
  });
  test('messages', async ({ page }) => {
    const m = (n: number, sender: 'coach' | 'client', text: string, ago: number) => ({ id: `bbbbbbbb-0000-4000-8000-${String(n).padStart(12, '0')}`, membership_id: id(2), sender, body: text, deleted: false, created_at: iso(ago), client_id: sender === 'coach' ? id(900 + n) : null });
    await web(page, { gyms: COACH, members: crew(5), path: `${memberPath(id(2))}/messages`, coaching: { messages: [m(1, 'client', 'ينفع أبدّل الخميس بالجمعة؟', 9_000_000), m(2, 'coach', 'أكيد، الجمعة تمام.', 8_000_000), m(3, 'client', 'خلّصت بنش وضهر النهارده', 1_200_000)], coachReadAt: {} } });
    const box = page.getByLabel(t('coach.msg.composeLabel', { name: KARIM })); await box.waitFor();
    await shot(page, 'c_msg0', { box });
    await box.fill('عاش! زوّد السحب المرة الجاية'); await box.press('Control+Enter'); await expect(page.getByTestId('msg')).toHaveCount(4);
    await shot(page, 'c_msg1', { last: page.getByTestId('msg').last(), box });
  });
  test('fees', async ({ page }) => {
    await web(page, { gyms: COACH, members: crew(5), path: `${G}/members/${id(2)}/payments`, coaching: { fees: { [id(2)]: 150_000 }, payments: [] } });
    await page.getByTestId('fees-record').click();
    await shot(page, 'c_fee0', { save: page.getByTestId('fees-record-save') });
    await page.getByTestId('fees-record-save').click(); await expect(page.getByRole('dialog')).toHaveCount(0);
    await shot(page, 'c_fee1', { until: page.getByTestId('fees-until') });
  });
});

test.describe('gym', () => {
  test('members and codes', async ({ page }) => {
    await web(page, { gyms: GYM, members: crew(12), path: `${G}/members` });
    await page.getByRole('row').nth(5).waitFor(); await shot(page, 'g_members', {});
    await page.goto(ADD_PATH);
    await page.getByText(t('imp.upload'), { exact: true }).waitFor(); await shot(page, 'g_add0', { up: page.getByText(t('imp.upload'), { exact: true }) });
    await chooseFile(page, { name: 'members.xlsx', mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', buffer: xlsx([['الاسم'], ...NAMES.slice(0, 12).map((n) => [n])]) });
    const use = page.getByRole('button', { name: t('imp.use', { count: 12 }) }); await use.waitFor(); await top(page, use, 480); await shot(page, 'g_add1', { use });
    await use.click(); await shot(page, 'g_add2', { make: page.getByRole('button', { name: t('add.make', { count: 12 }) }) });
    await page.getByRole('button', { name: t('add.make', { count: 12 }) }).click();
    await expect(page.getByRole('table').getByRole('row')).toHaveCount(13, { timeout: 20_000 }); await page.waitForTimeout(1500);
    await shot(page, 'g_codes', { check: page.getByRole('button', { name: t('add.check', { count: 12 }) }) });
    await page.getByRole('button', { name: t('add.check', { count: 12 }) }).click();
    await expect(page.getByRole('button', { name: t('add.print', { count: 12 }) })).toBeEnabled({ timeout: 20_000 });
    await shot(page, 'g_print', { print: page.getByRole('button', { name: t('add.print', { count: 12 }) }) });
    await page.getByRole('button', { name: t('add.print', { count: 12 }) }).click(); await page.waitForTimeout(400); await page.emulateMedia({ media: 'print' });
    await page.locator('.print-page').first().screenshot({ path: `${IMG}/web/g_cards.jpg`, type: 'jpeg', quality: 92 });
  });
  test('status', async ({ page }) => {
    const people = crew(8); const layla = people[2]; if (layla) { layla.status = 'pending'; layla.joined_at = null; layla.last_workout_at = null; }
    await web(page, { gyms: GYM, members: people, path: `${G}/members`, invites: [{ id: id(300), gym_id: GYM_A.id, membership_id: id(3), kind: 'join', created_at: iso(DAY), expires_at: iso(-6 * DAY), used_at: null, revoked_at: null }] });
    const row = page.getByRole('row').filter({ hasText: MONA }); await row.waitFor(); await top(page, row, 330); await shot(page, 'g_status0', { row });
    if (layla) { layla.status = 'active'; layla.joined_at = iso(0); } await page.reload(); await row.waitFor(); await top(page, row, 330); await shot(page, 'g_status1', { row });
  });
  test('template', async ({ page }) => {
    const TPL = 'f0000000-0000-4000-8000-00000000000a'; const all = crew(13); const link = () => plan({ template_id: TPL, template_version: 1 }, false);
    await web(page, { gyms: GYM, members: all, path: `${memberPath(id(2))}/plan`, templates: [{ id: TPL, gym_id: GYM_A.id, name: { ar: 'دفع وسحب', en: 'Push / Pull' }, body: body(false), version: 1, updated_at: iso(DAY) }], plans: Object.fromEntries(all.slice(1).map((m) => [m.id, link()])) });
    const sets = page.getByLabel(t('plan.setsFor', { name: 'فراشة' })); await sets.fill('4'); await sets.press('Enter');
    await top(page, sets, 420); await shot(page, 'g_tpl0', { sets, save: page.getByRole('button', { name: t('plan.save') }) });
    await page.getByRole('button', { name: t('plan.save') }).click(); await page.getByText(t('plan.saved', { name: KARIM })).waitFor();
    await page.getByRole('button', { name: t('tpl.applyAll') }).click(); const dialog = page.getByRole('dialog'); const go = dialog.getByRole('button', { name: t('tpl.applyGo', { count: 12 }) }); await go.waitFor();
    await shot(page, 'g_tpl1', { go }); await go.click(); await dialog.getByText(t('tpl.applyDone', { ok: 12, total: 12 })).waitFor(); await shot(page, 'g_tpl2', {});
  });
  test('exercises', async ({ page }) => {
    const SEC = '00000000-0000-4000-8000-0000000000a1';
    await web(page, { gyms: GYM, path: `${G}/exercises`, gymSections: { sections: [{ id: SEC, gym_id: GYM_A.id, parent_id: null, name_ar: 'يوم الصدر', name_en: 'Chest day', position: 1 }] } });
    await page.getByRole('button', { name: t('gs.newExercise') }).click(); const dialog = page.getByRole('dialog');
    await dialog.getByLabel(t('name.ar')).fill('دفع جهاز Power'); await dialog.getByLabel(t('name.en')).fill('Power Chest Press');
    await dialog.getByLabel(t('gs.field.section')).selectOption(SEC); await shot(page, 'g_ex0', { create: dialog.getByRole('button', { name: t('gs.create') }) });
    await page.goto(`${G}/exercises/flat_db_press`);
    await page.locator('input[type="file"]').setInputFiles(`${IMG}/machine.png`); await page.getByRole('button', { name: t('up.upload') }).waitFor();
    await top(page, page.getByRole('heading', { level: 3, name: t('up.title') }), 200); await shot(page, 'g_ex1', { up: page.getByRole('button', { name: t('up.upload') }) });
    await page.getByRole('button', { name: t('steps.editOwn') }).click(); await page.getByRole('button', { name: t('steps.add') }).click();
    await page.getByLabel(t('steps.arLabel', { n: 1 })).fill('ظبّط الكرسي على 4'); await page.getByLabel(t('steps.arLabel', { n: 2 })).fill('ادفع لقدّام واقف ثانية');
    await page.getByLabel(t('steps.enLabel', { n: 1 })).fill('Set the seat to 4'); await page.getByLabel(t('steps.enLabel', { n: 2 })).fill('Push forward and hold one second');
    await top(page, page.getByRole('heading', { level: 2, name: t('steps.title') }), 90); await shot(page, 'g_ex2', { add: page.getByRole('button', { name: t('steps.add') }), one: page.getByLabel(t('steps.arLabel', { n: 1 })) });
  });
  test('progress', async ({ page }) => {
    await web(page, { gyms: GYM, members: crew(6), path: memberPath(id(2)), progress: { [id(2)]: progress }, plans: { [id(2)]: plan() } });
    const panel = page.getByRole('region', { name: t('prog.title', { gym: GYM_A.name }) }); await panel.waitFor(); await top(page, panel); await shot(page, 'g_prog0', {});
    const pick = panel.getByLabel(t('prog.exPick'), { exact: true }); await top(page, pick, 130); await shot(page, 'g_prog1', { rec: panel.getByText(/رقم جديد/) });
    const cardio = panel.getByRole('heading', { name: t('prog.cardioTitle') }); await top(page, cardio); await shot(page, 'g_prog2', { table: panel.getByRole('table', { name: t('prog.cardioSumTitle') }) });
  });
  test('captain', async ({ page }) => {
    const c = person(20, 'كابتن عمر', { role: 'captain', staff_permissions: ['templates_exercises', 'members_view', 'members_plans'], all_trainees: true });
    await web(page, { gyms: GYM, members: [...crew(6), c], path: memberPath(id(20)) });
    const h = page.getByText(t('staff.title')); await h.first().waitFor(); await top(page, h, 100); await shot(page, 'g_staff', { panel: h });
  });
  for (const [k, name] of [['navy', 'brand.navy'], ['orange', 'brand.orange'], ['purple', 'brand.purple']] as const) test(`colour ${k}`, async ({ page }) => {
    await web(page, { gyms: GYM, path: `${G}/settings` }); const b = page.getByRole('button', { name: new RegExp(t(name)) }).first(); await b.click(); await top(page, b, 220); await shot(page, `g_col_${k}`, { b });
  });
  test('news', async ({ page }) => {
    await web(page, { gyms: GYM, path: `${G}/announcements` });
    await page.getByTestId('ann-title').fill('الجمعة إجازة'); await page.getByTestId('ann-body').fill('بنصلّح التكييف. راجعين السبت الساعة 8 الصبح.'); await shot(page, 'g_ann0', { send: page.getByTestId('ann-send'), prev: page.getByTestId('ann-preview-title') });
    await page.getByTestId('ann-send').click(); await page.getByTestId('ann-confirm').waitFor(); await shot(page, 'g_ann1', { ok: page.getByTestId('ann-confirm') });
  });
  test('owner', async ({ page }) => {
    const a = { gym_id: GYM_A.id, refs: {}, seen: false };
    const alerts = [{ ...a, id: 3, kind: 'cash_difference', at: iso(300_000), staff_name: 'هنا', amount: -7_500, reason: null }, { ...a, id: 2, kind: 'discount_over_limit', at: iso(900_000), staff_name: 'هنا', amount: null, reason: null }];
    await web(page, { gyms: GYM, path: `${G}/today`, weeklySummary: seedWeeklySummary({ week_start: '2026-12-12', week_end: '2026-12-18' }), alerts, report: seedReport({ attention: [] }), desks: [] });
    const h = page.getByRole('heading', { name: /الأسبوع اللي فات/ }); await h.waitFor(); await top(page, h, 120); await shot(page, 'o_week', { h });
    await page.goto(`${G}/alerts`); await page.getByText(/الدرج/).first().waitFor(); await shot(page, 'o_alerts', { first: page.getByText(/الدرج/) });
  });
});

const desk = (name: string, seed: Seed, setup: (k: DeskFake) => Promise<unknown>, run: (page: Page, k: DeskFake) => Promise<void>) => test(`desk ${name}`, async ({ page, desk: k }) => {
  await k.seed(seed); await setup(k); if (name !== 'cash') await k.shift(50_000);
  k.db.raw.exec("UPDATE packages SET name = CASE WHEN days > 45 THEN 'شهرين' ELSE 'شهري' END"); await openDesk(page, k, 'ar', 'dark'); await signInReady(page, 'Owner', OWNER_PIN); await run(page, k);
});
const people = async (k: DeskFake) => { await k.member(KARIM, { start: -2, days: 60, pay: 50_000, phone: '01000000001' }); await k.member(YASSIN, { start: -29, days: 28, pay: 50_000 }); await k.member(MONA, { start: -27, days: 30, pay: 50_000, phone: '01000000002' }); await k.member('هنا سامح', { start: 0, pay: 20_000 }); await k.member('عمر نبيل', { start: -10, pay: 50_000 }); };
const scan = async (page: Page, code: string) => { await page.keyboard.type(code); await page.keyboard.press('Enter'); await expect(page.locator('input[data-scan]')).toHaveValue(''); await page.waitForTimeout(200); };
const go = (page: Page, key: Parameters<typeof dk>[1]) => page.getByRole('button', { name: d(key), exact: true }).first().click();

test.describe('desk', () => {
  test.use({ baseURL: 'http://localhost:4174' });
  desk('check-in', {}, people, async (page) => {
    await page.keyboard.press('F2'); await expect(page.getByLabel(d('dk.ci.scan.label'))).toBeFocused(); await scan(page, 'A00000005'); await scan(page, 'A00000003'); await shot(page, 'd_ready', {});
    await scan(page, 'A00000001'); await shot(page, 'd_ok', { res: page.locator('.dk-result') }); await scan(page, 'A00000002'); await shot(page, 'd_no', { res: page.locator('.dk-result') });
  });
  desk('sell', {}, async (k) => { await k.member(MONA, { start: -27, days: 30, pay: 50_000 }); await k.member(KARIM, { start: -2, days: 60, pay: 50_000 }); }, async (page) => {
    await go(page, 'dk.nav.members'); await page.getByRole('searchbox', { name: d('dk.members.search') }).fill('منى'); await expect(page.locator('.dk-panel h2')).toHaveText(MONA);
    await page.locator('.dk-panel-acts .btn.pri').click(); await page.locator('.dk-sum').waitFor(); await shot(page, 'd_sell', { sum: page.locator('.dk-sum') });
  });
  desk('till', {}, async (k) => { const b = await k.product('بروتين بار', 4_500); await k.stock(b, 30); const w = await k.product('مياه 1.5 لتر', 1_000, { barcode: '6221', low: 5 }); const c = await k.product('كرياتين 300 جم', 85_000, { barcode: '6222' }); await k.stock(w, 24); await k.stock(c, 12); }, async (page) => {
    await go(page, 'dk.nav.sales'); await page.locator('.dk-tile').first().waitFor(); await page.locator('.dk-tile', { hasText: 'مياه' }).click(); await page.locator('.dk-tile', { hasText: 'بروتين' }).click(); await expect(page.locator('.dk-bill-lines li')).toHaveCount(2); await shot(page, 'd_till', {});
  });
  desk('expense', {}, async (k) => { await k.expense('cleaning', 6_000, { note: 'صابون' }); await k.expense('maintenance', 40_000, { note: 'سير المشاية' }); }, async (page) => { await go(page, 'dk.nav.expenses'); await page.getByLabel(d('dk.exp.f.amount')).fill('120'); await shot(page, 'd_exp', { b: page.getByRole('button', { name: d('dk.exp.f.submit') }) }); });
  desk('cash', {}, async (k) => { await k.shift(50_000); await people(k); }, async (page) => {
    await go(page, 'dk.nav.cash'); const f = page.getByLabel(d('dk.cash.count.label')); await f.waitFor(); await shot(page, 'd_cash0', { f }); await f.fill('2700'); await page.waitForTimeout(200); await shot(page, 'd_cash1', { diff: page.locator('.dk-diff') });
  });
  desk('debt', {}, people, async (page) => {
    await go(page, 'dk.nav.members'); await page.getByRole('button', { name: new RegExp(d('dk.members.tab.debt')) }).click(); await page.getByRole('tab', { name: d('dk.mp.tab.payments') }).click(); await page.getByRole('button', { name: d('dk.mp.collect'), exact: true }).click(); await page.getByRole('dialog').waitFor(); await shot(page, 'd_debt', { dlg: page.getByRole('dialog') });
  });
  desk('backup', { copies: 2 }, people, async (page) => { await go(page, 'dk.nav.backup'); await page.getByRole('heading', { name: d('dk.bk.live.title') }).waitFor(); await shot(page, 'd_backup', {}); });
  desk('follow-up', {}, async (k) => { await people(k); await k.member('سلمى طارق', { start: -25, days: 30, pay: 50_000, phone: '01000000003' }); await k.member('مازن شريف', { start: -20, days: 60, pay: 50_000, phone: '01000000004' }); }, async (page) => {
    await go(page, 'dk.nav.followup'); const rows = page.locator('.dk-table tbody tr'); await rows.first().waitFor(); const wa = page.getByRole('button', { name: /واتساب/ }); await shot(page, 'd_fu0', { wa, rows });
    await wa.first().click(); await page.waitForTimeout(400); await shot(page, 'd_fu1', { rows }); await page.getByRole('button', { name: new RegExp(d('dk.fu.list.inactive')) }).click(); await page.waitForTimeout(300); await shot(page, 'd_gone', { rows });
  });
  desk('requests', {}, async (k) => {
    const a = await k.member(KARIM, { phone: '01000000001', start: -27, days: 30, pay: 50_000 }); const b = await k.member(MONA, { start: -10, days: 30, pay: 50_000 });
    const row = (n: number, customer: string, over: Record<string, unknown>) => ({ table: 'member_requests', row: { id: `0194a1b2-0000-7000-8000-00000000e00${String(n)}`, customer_id: customer, kind: 'renew', status: 'pending', created_at: Date.now() - 600_000 * n, updated_at: Date.now() - 600_000 * n, closed_at: null, package_id: null, package_name: '3 شهور', price: 90_000, method: 'transfer', payer: KARIM, reference: '4471', subscription_id: null, reason: null, decided_by: null, decided_at: null, decline_reason: null, checking_note: null, fail_code: null, close_note: null, done_at: null, server_seq: n, ...over } });
    k.pullRows.push(row(1, a.id, {}), row(2, b.id, { kind: 'freeze', package_name: null, price: null, method: null, payer: null, reference: null, reason: 'سفر' }));
  }, async (page) => { await go(page, 'dk.nav.requests'); await page.getByText(KARIM).first().click({ timeout: 15_000 }); await page.waitForTimeout(300); await shot(page, 'd_req', { ok: page.getByRole('button', { name: /اقبل/ }) }); });
});
