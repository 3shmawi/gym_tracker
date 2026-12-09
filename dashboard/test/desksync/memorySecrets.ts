import type { Secrets, SecretName } from '../../src/desksync/secrets';

export function memorySecrets(): Secrets & { values: Map<string, string> } {
  const values = new Map<string, string>();
  return {
    values,
    get: (name: SecretName) => Promise.resolve(values.get(name) ?? null),
    set: (name: SecretName, value: string) => {
      values.set(name, value);
      return Promise.resolve();
    },
    delete: (name: SecretName) => {
      values.delete(name);
      return Promise.resolve();
    },
  };
}
