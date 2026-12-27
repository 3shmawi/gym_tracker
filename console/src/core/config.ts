// The one setting: our Supabase project's address. It is public.

export function parseSupabaseUrl(value: string | undefined): string {
  if (value === undefined || !/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(value)) {
    throw new Error('VITE_SUPABASE_URL must be your project address, ending in .supabase.co (docs/features/owner_console.md)');
  }
  return value;
}

export const apiBase = (supabaseUrl: string): string => `${supabaseUrl}/functions/v1/owner_api/`;
