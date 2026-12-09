import { invoke } from '@tauri-apps/api/core';

/** The only secrets the desk keeps (allow-listed again in `src-tauri/src/secrets.rs`). */
export type SecretName = 'desk_key' | 'backup_keys';

/** Windows Credential Manager through our own Rust commands. */
export interface Secrets {
  get(name: SecretName): Promise<string | null>;
  set(name: SecretName, value: string): Promise<void>;
  delete(name: SecretName): Promise<void>;
}

export function tauriSecrets(): Secrets {
  return {
    get: (name) => invoke<string | null>('secret_get', { name }),
    set: (name, value) => invoke<undefined>('secret_set', { name, value }),
    delete: (name) => invoke<undefined>('secret_delete', { name }),
  };
}
