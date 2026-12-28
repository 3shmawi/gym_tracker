// Steps the tests share, by test id so that they work in both languages.
import type { Console } from './console.ts';
import { expect } from './console.ts';

export interface Devices {
  /** The phone's passkey and the key in the USB port. */
  phone: string;
  usb: string;
}

export async function devices(owner: Console): Promise<Devices> {
  const keys = await owner.passkeys();
  const phone = await keys.add('internal');
  const usb = await keys.add('usb');
  await keys.only(phone);
  return { phone, usb };
}

export async function redeem(owner: Console, code = owner.db.newCode()): Promise<void> {
  await owner.page.getByTestId('to-recovery').click();
  await owner.page.getByTestId('code').fill(code);
  await owner.page.getByTestId('redeem').click();
}

/** From the setup screen: two passkeys on two devices. */
export async function saveTwo(owner: Console, d: Devices): Promise<void> {
  await owner.keys.only(d.phone);
  await owner.page.getByTestId('save-passkey').click();
  await expect(owner.page.getByTestId('apple')).toBeVisible();
  await owner.keys.only(d.usb);
  await owner.page.getByTestId('save-passkey').click();
  await expect(owner.page.getByTestId('done-sign-in')).toBeVisible();
  await owner.keys.only(d.phone);
}

/** Signs in, which lands on the list of gyms. */
export async function signInToGyms(owner: Console): Promise<void> {
  await owner.page.getByTestId('sign-in').click();
  await expect(owner.page.getByTestId('nav-gyms')).toHaveAttribute('aria-current', 'page');
  await expect(owner.page.getByTestId('loading')).toHaveCount(0);
}

/** Signs in and opens Security. */
export async function signIn(owner: Console): Promise<void> {
  await signInToGyms(owner);
  await owner.page.getByTestId('nav-security').click();
  await expect(owner.page.getByTestId('log')).toBeVisible();
}

/** First setup and the first sign-in. */
export async function setUp(owner: Console): Promise<Devices> {
  const d = await devices(owner);
  await owner.open();
  await redeem(owner);
  await saveTwo(owner, d);
  await owner.page.getByTestId('done-sign-in').click();
  await signIn(owner);
  return d;
}

/**
 * From the Security screen: one more passkey, on a spare key that is plugged in
 * only to be saved on: a key holding none of the passkeys can fail a
 * confirmation before the right one answers.
 */
export async function addThird(owner: Console, d: Devices, label?: string): Promise<void> {
  const before = await owner.page.getByTestId('revoke').count();
  await owner.page.getByTestId('add').click();
  if (label !== undefined) await owner.page.getByTestId('label').fill(label);
  await owner.keys.only(d.phone);
  await owner.page.getByTestId('dialog-confirm').click();
  await expect(owner.page.getByTestId('dialog-save')).toBeVisible();
  const spare = await owner.keys.add('usb');
  await owner.keys.only(spare);
  await owner.page.getByTestId('dialog-save').click();
  await expect(owner.page.getByTestId('revoke')).toHaveCount(before + 1);
  await owner.keys.remove(spare);
  await owner.keys.only(d.phone);
}
