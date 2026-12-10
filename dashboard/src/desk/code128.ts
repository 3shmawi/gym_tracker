// Code 128, subset B (printable ASCII 32–126) as bar/space module widths.
// Pure: the card view draws one <rect> per bar from these widths.

/** Bar/space widths of the 107 patterns (symbols 0–105 and the stop pattern), starting with a bar. */
export const PATTERNS: readonly string[] = [
  '212222', '222122', '222221', '121223', '121322', '131222', '122213', '122312', '132212', '221213',
  '221312', '231212', '112232', '122132', '122231', '113222', '123122', '123221', '223211', '221132',
  '221231', '213212', '223112', '312131', '311222', '321122', '321221', '312212', '322112', '322211',
  '212123', '212321', '232121', '111323', '131123', '131321', '112313', '132113', '132311', '211313',
  '231113', '231311', '112133', '112331', '132131', '113123', '113321', '133121', '313121', '211331',
  '231131', '213113', '213311', '213131', '311123', '311321', '331121', '312113', '312311', '332111',
  '314111', '221411', '431111', '111224', '111422', '121124', '121421', '141122', '141221', '112214',
  '112412', '122114', '122411', '142112', '142211', '241211', '221114', '413111', '241112', '134111',
  '111242', '121142', '121241', '114212', '124112', '124211', '411212', '421112', '421211', '212141',
  '214121', '412121', '111143', '111341', '131141', '114113', '114311', '411113', '411311', '113141',
  '114131', '311141', '411131', '211412', '211214', '211232', '2331112',
];

export const START_B = 104;
export const STOP = 106;
export const MAX_LENGTH = 40;

/** The symbol values of a value: start B, one per character, the checksum (mod 103). Stop is not included. */
export function code128Symbols(value: string): number[] {
  if (value.length === 0 || value.length > MAX_LENGTH) throw new RangeError('barcode text must be 1–40 characters');
  const symbols = [START_B];
  let sum = START_B;
  for (let i = 0; i < value.length; i += 1) {
    const code = value.charCodeAt(i);
    if (code < 32 || code > 126) throw new RangeError('barcode text must be printable ASCII');
    const symbol = code - 32;
    symbols.push(symbol);
    sum += symbol * (i + 1);
  }
  symbols.push(sum % 103);
  return symbols;
}

/** Module widths, bar first, alternating bar/space, ending with the stop's final bar. */
export function code128(value: string): number[] {
  const widths: number[] = [];
  for (const symbol of [...code128Symbols(value), STOP]) {
    const pattern = PATTERNS[symbol];
    if (pattern === undefined) throw new RangeError('bad symbol');
    for (const digit of pattern) widths.push(Number(digit));
  }
  return widths;
}
