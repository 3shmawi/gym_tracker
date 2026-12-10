import { useEffect, useState } from 'preact/hooks';
import { loadReduceEffects, saveReduceEffects } from '../core/prefs';

export { REDUCE_KEY } from '../core/prefs';
const EVENT = 'azm-desk-reduce';

/** "Reduce effects" (slow computers): kept on this computer only, never synced. */
export const readReduceEffects = loadReduceEffects;

/** Saves the choice, puts the class on the page root and tells the shell. */
export function setReduceEffects(on: boolean): void {
  saveReduceEffects(on);
  document.documentElement.classList.toggle('dk-reduce', on);
  window.dispatchEvent(new Event(EVENT));
}

/** The current choice; applies the class to the page root while mounted. */
export function useReduceEffects(): boolean {
  const [on, setOn] = useState(readReduceEffects);
  useEffect(() => {
    document.documentElement.classList.toggle('dk-reduce', on);
  }, [on]);
  useEffect(() => {
    const sync = () => {
      setOn(readReduceEffects());
    };
    window.addEventListener(EVENT, sync);
    return () => {
      window.removeEventListener(EVENT, sync);
    };
  }, []);
  return on;
}
