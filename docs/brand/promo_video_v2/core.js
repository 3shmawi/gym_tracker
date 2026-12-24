// Shared helpers: deterministic timeline (from the first promo's timeline.js).
// Everything on screen is a function of t; __seek(t) draws exactly that frame.
const $ = (s, r = document) => (typeof s === 'string' ? r.querySelector(s) : s);
const $$ = (s, r = document) => (typeof s === 'string' ? [...r.querySelectorAll(s)] : (s instanceof Element) ? [s] : [...s]);
const TK = [];
const tick = f => TK.push(f);
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x));
const lerp = (a, b, k) => a + (b - a) * k;
const P = (t, a, d) => clamp((t - a) / d);           // progress of t in [a, a+d]
const eo = x => 1 - Math.pow(1 - x, 3);               // ease out
const eo5 = x => 1 - Math.pow(1 - x, 5);
const ei = x => x * x * x;
const eio = x => (x < .5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2);
const back = x => { const c = 1.9; return 1 + (c + 1) * Math.pow(x - 1, 3) + c * Math.pow(x - 1, 2); };
function rng(seed) { let s = seed; return () => { s |= 0; s = (s + 0x6D2B79F5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; }
const el = (html, parent) => { const d = document.createElement('div'); d.innerHTML = html.trim(); const n = d.firstElementChild; if (parent) parent.appendChild(n); return n; };
const show = (n, on) => { n.style.visibility = on ? 'visible' : 'hidden'; };
window.__seek = t => { for (const f of TK) f(t); };
