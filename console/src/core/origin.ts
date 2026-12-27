/** The only address the console works at. Equal to owner_api's (test/security/console_test.dart). */
export const ORIGIN = 'https://azm-owner.pages.dev';

/** `dev` allows `npm run dev` on localhost; a production build passes false. */
export const rightAddress = (origin: string, dev: boolean): boolean =>
  origin === ORIGIN || (dev && /^http:\/\/localhost(:\d+)?$/.test(origin));
