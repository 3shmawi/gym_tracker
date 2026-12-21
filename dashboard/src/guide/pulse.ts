// Points at a control after the page opened: finds `[data-guide-target="<id>"]`, scrolls it into view and
// outlines it for two seconds. No library, no overlay. Nothing at all with reduced motion, and nothing
// (the page just opens) when the control is not there.

export const PULSE_CLASS = 'guide-pulse';
export const PULSE_MS = 2000;
/** The page may still be loading its data: look for the control this long. */
const WAIT_MS = 3000;
const STEP_MS = 100;

let running: ReturnType<typeof setTimeout> | null = null;
let lit: HTMLElement | null = null;

const reducedMotion = (): boolean => typeof window.matchMedia === 'function' && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

export function pulseTarget(id: string, root: ParentNode = document): void {
  if (running !== null) clearTimeout(running);
  running = null;
  lit?.classList.remove(PULSE_CLASS);
  lit = null;
  if (reducedMotion()) return;
  // Ids are fixed lower-case words (actions.ts), never typed text.
  const selector = `[data-guide-target="${id}"]`;
  let waited = 0;
  const look = (): void => {
    running = null;
    const el = root.querySelector<HTMLElement>(selector);
    if (el === null) {
      waited += STEP_MS;
      if (waited <= WAIT_MS) running = setTimeout(look, STEP_MS);
      return;
    }
    el.scrollIntoView({ block: 'center' });
    el.classList.add(PULSE_CLASS);
    lit = el;
    running = setTimeout(() => {
      el.classList.remove(PULSE_CLASS);
      lit = null;
      running = null;
    }, PULSE_MS);
  };
  // The page switches in the next tick (navigation, then render).
  running = setTimeout(look, STEP_MS);
}
