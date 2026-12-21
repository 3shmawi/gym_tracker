// Text in a form that matches across spellings, for the help search: a port of the app's
// `lib/core/text/text_normalize.dart`. Typed text is untrusted: it is only ever compared.

// Control characters and the bidi embedding / override / isolate marks that can flip how a text reads.
// eslint-disable-next-line no-control-regex
const INVISIBLE = /[\u0000-\u001F\u007F-\u009F\u200E\u200F\u202A-\u202E\u2066-\u2069]/g;
const SPACES = /\s+/g;
const DIACRITICS = /[\u064B-\u065F\u0670\u0640]/g;

/** One line, lower case, no Arabic diacritics or tatweel, alef / yaa / taa marbuta variants unified, runs of spaces as one. */
export function normalizeText(text: string): string {
  return text
    .replace(INVISIBLE, ' ')
    .replace(SPACES, ' ')
    .trim()
    .toLowerCase()
    .replace(DIACRITICS, '')
    .replace(/[أإآٱ]/g, 'ا')
    .replace(/ى/g, 'ي')
    .replace(/ة/g, 'ه')
    .replace(/ؤ/g, 'و')
    .replace(/ئ/g, 'ي');
}
