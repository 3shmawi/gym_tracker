// The Access fixtures (test/fixtures/import/README.md) and a few small fake sources.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';

const DIR = join(process.cwd(), 'test', 'fixtures', 'import');

export const fixture = (name: string): Uint8Array => new Uint8Array(readFileSync(join(DIR, name)));
