import { useEffect, useState } from 'preact/hooks';

/** "Reduce effects" (slow computers): kept on this computer only, never synced. */
export const REDUCE_KEY = 'azm.desk.reduceEffects';
const EVENT = 'azm-desk-reduce';

export function readReduceEffects(): boolean {
  try {
    return window.localStorage.getItem(REDUCE_KEY) === '1';
  } catch {
    return false;
  }
}

/** Saves the choice, puts the class on the page root and tells the shell. */
export function setReduceEffects(on: boolean): void {
  try {
    window.localStorage.setItem(REDUCE_KEY, on ? '1' : '0');
  } catch {
    // Storage off: the choice lasts until the window closes.
  }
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
