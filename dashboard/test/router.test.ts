import { describe, expect, it } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';

const ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';

describe('parsePath', () => {
  it('knows the fixed paths', () => {
    expect(parsePath('/')).toEqual({ name: 'home' });
    expect(parsePath('/sign-in')).toEqual({ name: 'sign_in' });
    expect(parsePath('/gyms/')).toEqual({ name: 'gyms' });
  });
  it('accepts a lowercase uuid gym id', () => {
    expect(parsePath(`/g/${ID}/members`)).toEqual({ name: 'members', gymId: ID });
    expect(parsePath(`/g/${ID}/members/`)).toEqual({ name: 'members', gymId: ID });
  });
  it('rejects bad ids and odd paths', () => {
    expect(parsePath(`/g/${ID.toUpperCase()}/members`).name).toBe('not_found');
    expect(parsePath('/g/not-a-uuid/members').name).toBe('not_found');
    expect(parsePath(`/g/${ID}/members/extra`).name).toBe('not_found');
    expect(parsePath('//evil.example').name).toBe('not_found');
    expect(parsePath('/%2e%2e/').name).toBe('not_found');
    expect(parsePath('/nope').name).toBe('not_found');
  });
  it('opens the activity page (migration 0031); the gym id must be a UUID and nothing may follow', () => {
    expect(parsePath(`/g/${ID}/activity`)).toEqual({ name: 'activity', gymId: ID });
    expect(parsePath(`/g/${ID}/activity/`)).toEqual({ name: 'activity', gymId: ID });
    expect(pathOf({ name: 'activity', gymId: ID })).toBe(`/g/${ID}/activity`);
    for (const bad of ['/g/x/activity', `/g/${ID}/activity/extra`, `/g/${ID.toUpperCase()}/activity`, `/g/${ID}/activity?x=1/../`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
  });
  it('opens the front desk page; the gym id must be a UUID and nothing may follow', () => {
    expect(parsePath(`/g/${ID}/desk`)).toEqual({ name: 'desk', gymId: ID });
    expect(parsePath(`/g/${ID}/desk/`)).toEqual({ name: 'desk', gymId: ID });
    expect(pathOf({ name: 'desk', gymId: ID })).toBe(`/g/${ID}/desk`);
    for (const bad of ['/g/x/desk', `/g/${ID}/desk/extra`, `/g/${ID.toUpperCase()}/desk`, `/g/${ID}/desk?x=1/../`, `/g/${ID}/desk%2f..`, '//desk', `/g/${ID}//desk`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
  });
  it('opens Today, Follow-up and Alerts (W4b, N2b); the gym id must be a UUID and nothing may follow', () => {
    for (const name of ['today', 'followup', 'alerts'] as const) {
      expect(parsePath(`/g/${ID}/${name}`)).toEqual({ name, gymId: ID });
      expect(parsePath(`/g/${ID}/${name}/`)).toEqual({ name, gymId: ID });
      expect(pathOf({ name, gymId: ID })).toBe(`/g/${ID}/${name}`);
      for (const bad of [`/g/x/${name}`, `/g/${ID}/${name}/extra`, `/g/${ID.toUpperCase()}/${name}`, `/g/${ID}/${name}?x=1/../`, `/g/${ID}/${name}%2f..`, `/g/${ID}//${name}`]) {
        expect(parsePath(bad).name, bad).toBe('not_found');
      }
    }
  });
  it('Follow-up opens on the list named by ?list=, and drops anything else', () => {
    for (const list of ['expiring', 'expired', 'debt', 'inactive'] as const) {
      expect(parsePath(`/g/${ID}/followup`, `?list=${list}`)).toEqual({ name: 'followup', gymId: ID, list });
      expect(pathOf({ name: 'followup', gymId: ID, list })).toBe(`/g/${ID}/followup?list=${list}`);
    }
    for (const bad of ['?list=other', '?list=', '?list=INACTIVE', '?list=inactive,debt', '?list[]=inactive', '?list=%00', '?x=1', '']) {
      expect(parsePath(`/g/${ID}/followup`, bad), bad).toEqual({ name: 'followup', gymId: ID });
    }
    expect(pathOf({ name: 'followup', gymId: ID })).toBe(`/g/${ID}/followup`);
    expect(parsePath(`/g/${ID}/followup/extra`, '?list=inactive').name).toBe('not_found');
  });
  it('opens Announcements (W8a); the gym id must be a UUID and nothing may follow', () => {
    expect(parsePath(`/g/${ID}/announcements`)).toEqual({ name: 'announcements', gymId: ID });
    expect(parsePath(`/g/${ID}/announcements/`)).toEqual({ name: 'announcements', gymId: ID });
    expect(pathOf({ name: 'announcements', gymId: ID })).toBe(`/g/${ID}/announcements`);
    expect(parsePath(`/g/${ID}/requests`)).toEqual({ name: 'requests', gymId: ID });
    expect(parsePath(`/g/${ID}/requests/`)).toEqual({ name: 'requests', gymId: ID });
    expect(pathOf({ name: 'requests', gymId: ID })).toBe(`/g/${ID}/requests`);
    for (const bad of ['/g/x/requests', `/g/${ID}/requests/extra`, `/g/${ID.toUpperCase()}/requests`, `/g/${ID}/requests%2f..`, `/g/${ID}//requests`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
    for (const bad of ['/g/x/announcements', `/g/${ID}/announcements/extra`, `/g/${ID.toUpperCase()}/announcements`, `/g/${ID}/announcements?x=1/../`, `/g/${ID}/announcements%2f..`, `/g/${ID}//announcements`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
  });
  it('opens a member\'s plan (D3); both ids must be UUIDs', () => {
    expect(parsePath(`/g/${ID}/members/${ID}/plan`)).toEqual({ name: 'member_plan', gymId: ID, memberId: ID });
    expect(parsePath(`/g/${ID}/members/${ID}/plan/`)).toEqual({ name: 'member_plan', gymId: ID, memberId: ID });
    for (const bad of [`/g/${ID}/members/x/plan`, `/g/${ID}/members/${ID}/plan/extra`, `/g/${ID}/members/${ID.toUpperCase()}/plan`, `/g/${ID}/members/%2e%2e/plan`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
  });
  it('opens an exercise written into a plan, but only with the app\'s id shape', () => {
    expect(parsePath(`/g/${ID}/exercises/ex-lq3k9a`)).toEqual({ name: 'exercise', gymId: ID, exerciseId: 'ex-lq3k9a' });
    expect(parsePath(`/g/${ID}/exercises/ex-lq3k9a-2`).name).toBe('exercise');
    for (const bad of ['ex-', 'ex-UPPER', 'ex-a b', 'ex-%2e%2e', 'ex-<script>', 'x-lq3k9a', `ex-${'a'.repeat(21)}`, 'ex-a-12345']) {
      expect(parsePath(`/g/${ID}/exercises/${bad}`).name, bad).toBe('not_found');
    }
  });
  it('opens the sections page, which is never an exercise id', () => {
    expect(parsePath(`/g/${ID}/exercises/sections`)).toEqual({ name: 'exerciseSections', gymId: ID });
    expect(parsePath(`/g/${ID}/exercises/sections/`)).toEqual({ name: 'exerciseSections', gymId: ID });
    expect(pathOf({ name: 'exerciseSections', gymId: ID })).toBe(`/g/${ID}/exercises/sections`);
    for (const bad of ['sections/extra', 'Sections', 'sections%2e', 'section', 'sections%00']) {
      expect(parsePath(`/g/${ID}/exercises/${bad}`).name, bad).toBe('not_found');
    }
    expect(parsePath('/g/not-a-uuid/exercises/sections').name).toBe('not_found');
  });
  it('opens a gym\'s own exercise, but only with its id shape', () => {
    expect(parsePath(`/g/${ID}/exercises/gx_m3k9w2a1`)).toEqual({ name: 'exercise', gymId: ID, exerciseId: 'gx_m3k9w2a1' });
    expect(pathOf({ name: 'exercise', gymId: ID, exerciseId: 'gx_m3k9w2a1' })).toBe(`/g/${ID}/exercises/gx_m3k9w2a1`);
    for (const bad of ['gx_', 'gx_abc', 'gx_ABCDEF', 'gx_abcdef-2', 'gx_abc def', 'gx_%2e%2e%2e%2e', 'gx_<script>', 'gx-abcdef', `gx_${'a'.repeat(21)}`, 'gx_abcdef/extra', 'GX_abcdef']) {
      expect(parsePath(`/g/${ID}/exercises/${bad}`).name, bad).toBe('not_found');
    }
  });
  it('quick actions of a member\'s plan have their own fixed paths', () => {
    expect(parsePath(`/g/${ID}/members/${ID}/plan/replace`)).toEqual({ name: 'member_plan', gymId: ID, memberId: ID, open: 'replace' });
    expect(parsePath(`/g/${ID}/members/${ID}/plan/copy`)).toEqual({ name: 'member_plan', gymId: ID, memberId: ID, open: 'copy' });
    expect(parsePath(`/g/${ID}/members/${ID}/plan/save-template/`)).toEqual({ name: 'member_plan', gymId: ID, memberId: ID, open: 'save_template' });
    expect(pathOf({ name: 'member_plan', gymId: ID, memberId: ID, open: 'save_template' })).toBe(`/g/${ID}/members/${ID}/plan/save-template`);
    for (const bad of ['delete', 'Copy', 'copy/extra', 'save_template', '%2e%2e', 'copy%00']) {
      expect(parsePath(`/g/${ID}/members/${ID}/plan/${bad}`).name, bad).toBe('not_found');
    }
  });
});
