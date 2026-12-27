// The browser's two passkey ceremonies, with their failures named.
import {
  startAuthentication,
  startRegistration,
  WebAuthnAbortService,
  type AuthenticationResponseJSON,
  type PublicKeyCredentialCreationOptionsJSON,
  type PublicKeyCredentialRequestOptionsJSON,
  type RegistrationResponseJSON,
} from '@simplewebauthn/browser';

export type CeremonyError = 'cancelled' | 'same_passkey' | 'passkey';
export type Ceremony<T> = { readonly ok: true; readonly response: T } | { readonly ok: false; readonly error: CeremonyError };

export function ceremonyError(error: unknown, creating: boolean): CeremonyError {
  const name = error instanceof Error ? error.name : '';
  if (name === 'NotAllowedError' || name === 'AbortError') return 'cancelled';
  if (creating && name === 'InvalidStateError') return 'same_passkey';
  return 'passkey';
}

export async function usePasskey(options: PublicKeyCredentialRequestOptionsJSON): Promise<Ceremony<AuthenticationResponseJSON>> {
  try {
    return { ok: true, response: await startAuthentication({ optionsJSON: options }) };
  } catch (error) {
    return { ok: false, error: ceremonyError(error, false) };
  }
}

export async function createPasskey(options: PublicKeyCredentialCreationOptionsJSON): Promise<Ceremony<RegistrationResponseJSON>> {
  try {
    return { ok: true, response: await startRegistration({ optionsJSON: options }) };
  } catch (error) {
    return { ok: false, error: ceremonyError(error, true) };
  }
}

/** Closes a prompt that belongs to a screen that is gone. */
export const cancelCeremony = (): void => {
  WebAuthnAbortService.cancelCeremony();
};
