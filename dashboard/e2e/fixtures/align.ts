import type { Page } from '@playwright/test';

/**
 * Text that starts on the wrong side of its own box: an English name at the left of an Arabic page, or an
 * Arabic one at the right of an English page. Typed fields, chat bubbles and centred or end-aligned text don't count.
 */
export function wrongSide(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const rtl = document.documentElement.dir === 'rtl';
    const found = new Set<string>();
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    const seen = new Set<Element>();
    while (walker.nextNode()) {
      const node = walker.currentNode;
      if ((node.textContent ?? '').trim() === '') continue;
      let box = node.parentElement;
      if (!box || box.closest('input,textarea,select,svg,.msg-text,.sr-only,.chart,.pv,[aria-hidden="true"]')) continue;
      while (box && getComputedStyle(box).display.startsWith('inline') && !getComputedStyle(box).display.startsWith('inline-')) box = box.parentElement;
      if (!box || seen.has(box)) continue;
      seen.add(box);
      const style = getComputedStyle(box);
      if (/flex|grid/.test(style.display) || /center|end/.test(style.textAlign) || style.textAlign === (rtl ? 'left' : 'right') || style.visibility === 'hidden') continue;
      const range = document.createRange();
      range.selectNodeContents(box);
      const rects = [...range.getClientRects()].filter((r) => r.width > 1 && r.height > 1);
      const outer = box.getBoundingClientRect();
      if (rects.length === 0 || outer.width < 4) continue;
      const left = Math.min(...rects.map((r) => r.left)) - outer.left - parseFloat(style.paddingLeft) - parseFloat(style.borderLeftWidth);
      const right = outer.right - Math.max(...rects.map((r) => r.right)) - parseFloat(style.paddingRight) - parseFloat(style.borderRightWidth);
      const [near, far] = rtl ? [right, left] : [left, right];
      if (near > 12 && far < 4) found.add(`${box.tagName.toLowerCase()}.${box.className}: ${box.textContent.trim().slice(0, 40)}`);
    }
    return [...found];
  });
}
