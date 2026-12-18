import { createContext } from 'preact';
import type { SignalSubscriber } from './realtime';

/** How pages reach the real-time signals; null (tests, no Realtime) means timer only. */
export const SignalsContext = createContext<SignalSubscriber | null>(null);
