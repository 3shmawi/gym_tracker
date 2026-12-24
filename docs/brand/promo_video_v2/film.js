// Everything after the intro. A film is two lists: captions and pictures. A picture is a phone
// (app.js), a window with real captures (web_shots.spec.ts), or both. The same pictures are laid out
// for 1920x1080 and again for 1080x1920; nothing is cropped from one to the other.
const Q = new URLSearchParams(location.search), FILM = Q.get('film') || 'master', VT = FILM !== 'master';

const film = $('#film'), W0 = VT ? 1080 : 1920;

// ---------- cues: what the soundtrack plays ----------
const CLK = { t: 0, sp: 1, a: 0, b: 0 }, CUES = new Set();
function cue(k, at, u) { const T = CLK.t + (at - u) / CLK.sp; if (T > CLK.a - .001 && T < CLK.b - .1) CUES.add(`${k} ${T.toFixed(3)}`); }

// ---------- captions ----------
function caption([a, b, title, sub, mode, eb], layer) {
  const cls = VT ? 'vert' : mode, n = el(`<div class="cp ${cls}">${eb ? `<div class="eb"><i></i>${eb}</div>` : ''}<div class="tt">${title.split(' ').map(w => `<span class="${/^[A-Za-z`.]+$/.test(w) ? 'en1' : ''}">${w}</span>`).join(' ')}</div>${sub ? `<div class="sb">${sub}</div>` : ''}</div>`, layer);
  const ws = $$('.tt span', n), s = $('.sb', n), e = $('.eb', n);
  tick(t => {
    const on = t >= a && t < b; n.style.display = on ? 'flex' : 'none'; if (!on) return; const u = t - a, out = P(t, b - .16, .16);
    ws.forEach((w, i) => { const k = eo5(P(u, .02 + i * .07, .38)); w.style.opacity = k; w.style.transform = `translateY(${(1 - k) * 46}px)`; });
    if (s) { const k = eo(P(u, .3, .4)); s.style.opacity = k; s.style.transform = `translateY(${(1 - k) * 20}px)`; } if (e) { e.style.opacity = P(u, 0, .3); $('i', e).style.width = `${44 * eo(P(u, 0, .5))}px`; }
    n.style.opacity = 1 - out;
  });
}

// ---------- a phone: rig [[u, y on the phone, scale]] keeps that y in the middle of its area ----------
const AREA = VT ? { x: 540, y: 1036 } : { x: 539, y: 540 };
function phoneVis(root, key, rig, area = AREA, k = 1) {
  const { n, f } = screen(key), q = s => $(s, n); root.appendChild(n); Object.assign(n.style, { position: 'absolute', left: 0, top: 0, transformOrigin: '0 0' });
  return (u, dur) => {
    let i = 0; while (i < rig.length - 1 && u >= rig[i + 1][0]) i++; const A = rig[i], B = rig[i + 1] || A, m = B === A ? 1 : eio(P(u, B[0] - .7, .7)), y = lerp(A[1], B[1], m), s = lerp(A[2], B[2], m) * k * (1 + .012 * u);
    const inn = eo5(P(u, 0, .35)); n.style.transform = `translate(${area.x - 209 * s}px,${area.y - y * s + (area.pop ? (1 - inn) * 500 : 0)}px) scale(${s})`; const sc = $('.scr', n); if (!area.pop && !root.dataset.keep) { sc.style.opacity = P(u, 0, .16); sc.style.transform = `translateY(${(1 - inn) * 60}px)`; } f(u, q, n);
  };
}

// ---------- a window: shots [{ s, at, to:[x,y,w,h], v:[…vertical], tap:[x,y,t], ring:[x,y,w,h,t], wipe:[x,y,w,h] }] ----------
const SIZE = { d: [1366, 768], c: [1240, 740], g: [1240, 740], o: [1240, 740], g_cards: [794, 1123] };
function winVis(root, box, shots, { bar = 'لوحة عزم', tilt = 0 } = {}) {
  const [x, y, w, h] = box, vw = w, vh = h - 38, n = el(`<div class="win" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px"><div class="bz"><i></i><i></i><i></i><span style="margin-inline-start:12px;font-family:Cairo,Inter">${bar}</span></div><div class="vw"></div><div class="rip"></div><svg class="cur" viewBox="0 0 24 24"><path d="M5 2l14 11-6.500.8 3.600 7-2.800 1.400-3.500-7L5 20z" fill="#fff" stroke="#07120C" stroke-width="1.400"/></svg></div>`, root);
  const L = shots.map(s => { const [iw, ih] = SIZE[s.s] || SIZE[s.s[0]]; const c = el(`<div class="cv" style="width:${iw}px;height:${ih}px"><img src="img/web/${s.s}.jpg" style="width:${iw}px;height:${ih}px">${s.ring ? '<div class="hl"></div>' : ''}</div>`, $('.vw', n)); return { ...s, c, iw, ih }; });
  const cam = (s, k) => { const r = (VT && s.v) || s.to || [0, 0, s.iw, s.ih]; let z = Math.min(vw / r[2], vh / r[3]) * (1 + .02 * k); z = Math.max(z, vw / s.iw, s.free ? 0 : vh / s.ih); const cl = (c, a, size) => (size * z <= a ? (a - size * z) / 2 : clamp(a / 2 - c * z, a - size * z, 0)); return [cl(r[0] + r[2] / 2, vw, s.iw), cl(r[1] + r[3] / 2, vh, s.ih), z]; };
  const taps = shots.filter(s => s.tap).map(s => ({ s, t: s.tap[2] }));
  return (u, dur) => {
    const e = eo5(P(u, 0, .5)); n.style.transform = tilt ? `perspective(2200px) rotateX(${(1 - e) * tilt}deg) translateY(${(1 - e) * 500}px) scale(${.9 + .1 * e})` : `translateY(${(1 - e) * 40}px)`; n.style.opacity = tilt ? P(u, 0, .2) : 1;
    taps.forEach(q => cue('tap', q.t, u)); shots.forEach(s => { if (s.snd) cue(s.snd, s.at, u); });
    let now = null; L.forEach((s, i) => {
      const nx = L[i + 1], on = u >= s.at && (!nx || u < nx.at + (nx.wipe ? 1 : .2)); s.c.style.display = on ? 'block' : 'none'; if (!on) return; const p = L[i - 1];
      const T0 = cam(s, u - s.at), m = p && !s.cut ? eio(P(u, s.at, .55)) : 1; let c = T0; if (p && p.iw === s.iw && !s.cut) { const F = cam(p, u - p.at); c = [0, 1, 2].map(j => lerp(F[j], T0[j], m)); }
      if (nx && u >= nx.at && nx.iw === s.iw && !nx.cut) { const F = cam(s, u - s.at), T = cam(nx, u - nx.at), mm = eio(P(u, nx.at, .55)); c = [0, 1, 2].map(j => lerp(F[j], T[j], mm)); }
      s.c.style.transform = `translate(${c[0]}px,${c[1]}px) scale(${c[2]})`; const img = $('img', s.c);
      if (s.wipe) { const k = P(u, s.at, s.wipe[4] || .9), r = s.wipe; s.c.style.opacity = 1; img.style.clipPath = k < 1 ? `inset(${r[1]}px ${s.iw - r[0] - r[2]}px ${s.ih - r[1] - r[3]}px ${r[0] + r[2] * (1 - k)}px)` : 'none'; } else s.c.style.opacity = i ? P(u, s.at, .18) : 1;
      if (s.ring) { const [a, b, cc, dd, t0] = s.ring, hl = $('.hl', s.c), k = P(u, t0, .3); hl.style.cssText = `left:${a - 6}px;top:${b - 6}px;width:${cc + 12}px;height:${dd + 12}px;opacity:${k};transform:scale(${1 + .06 * (1 - eo(k))})`; }
      now = { s, c };
    });
    const cu = $('.cur', n), rp = $('.rip', n), nt = taps.find(q => u < q.t + .5) || taps[taps.length - 1]; if (!nt || !now) { cu.style.display = rp.style.display = 'none'; return; }
    const at = L.find(z => z.s === nt.s.s && z.at === nt.s.at), cc = u >= at.at ? now.c : cam(at, 0), px = cc[0] + nt.s.tap[0] * cc[2], py = cc[1] + nt.s.tap[1] * cc[2] + 38, k = eio(P(u, nt.t - .75, .7));
    cu.style.display = rp.style.display = ''; cu.style.opacity = P(u, nt.t - .8, .2) * (1 - P(u, nt.t + .3, .2)); cu.style.transform = `translate(${lerp(px - 260, px, k) - 8}px,${lerp(py + 200, py, k) - 4}px) scale(${1 - .18 * Math.sin(Math.PI * P(u, nt.t - .05, .2))})`; const r = P(u, nt.t, .4); rp.style.cssText = `left:${px}px;top:${py}px;opacity:${r > 0 && r < 1 ? 1 - r : 0};transform:scale(${.4 + r})`;
  };
}

// ---------- where things go ----------
const BOX = VT ? { solo: [40, 525, 1000, 1010], duo: [40, 525, 1000, 480], phone: { x: 540, y: 1300, pop: 1 } } : { solo: [120, 216, 1680, 830], duo: [560, 216, 1290, 830], open: [180, 54, 1560, 960], phone: { x: 300, y: 540, pop: 1 } };
const clip = (root, y) => VT ? el(`<div class="lay" style="-webkit-mask:linear-gradient(#0000 ${y}px,#000 ${y + 34}px)"></div>`, root) : root; // a tall film: the phone never goes under the title
const ph = (key, rig) => root => phoneVis(root, key, VT ? [[0, 436, 1.2]] : rig, VT ? { x: 540, y: 1100 } : AREA);
const web = (shots, o) => root => winVis(root, BOX.solo, shots, o);
const open = (shots, o) => root => winVis(root, BOX.open || BOX.solo, shots, o);
const duo = (key, from, shots, o = {}) => root => { const w = winVis(root, BOX.duo, shots, o), lay = el('<div class="lay"></div>', root), p = phoneVis(clip(lay, 1022), key, VT ? [[0, o.vy || 230, 1.12]] : [[0, 436, 1.13]], BOX.phone); return (u, d) => { w(u, d); lay.style.display = u >= from ? '' : 'none'; if (u >= from) p(o.sync ? u : u - from + (o.skip || 0), d); }; };
const DK = { bar: 'Azm Desk' };

// ---------- the pictures ----------
const PIC = {
  next: ph('next', [[0, 436, 1.13], [1.1, 520, 1.62]]), trend: ph('trend', [[0, 480, 1.62], [4.7, 560, 1.4]]), log: ph('log', [[0, 436, 1.13], [.7, 590, 1.6], [4.9, 330, 1.7]]), rest: ph('rest', [[0, 590, 1.5], [1.2, 330, 1.45]]), superset: ph('superset', [[0, 436, 1.13], [.8, 420, 1.45]]),
  cardioPlan: ph('cardioPlan', [[0, 300, 1.4], [1.4, 260, 1.8]]), cardio: ph('cardio', [[0, 500, 1.2], [.6, 590, 1.65]]), history: ph('history', [[0, 330, 1.45], [2.2, 360, 1.75]]), record: ph('record', [[0, 480, 1.2], [1.4, 560, 1.7]]), levels: ph('levels', [[0, 330, 1.6]]), library: ph('library', [[0, 380, 1.4], [2.2, 400, 1.35]]), video: ph('video', [[0, 330, 1.45], [2, 330, 1.5]]),
  note: ph('note', [[0, 300, 1.6]]), body: ph('body', [[0, 300, 1.6], [1.8, 330, 1.5]]), compare: ph('compare', [[0, 436, 1.25]]), share: ph('share', [[0, 436, 1.7]]), move: ph('move', [[0, 330, 1.35], [3, 480, 1.25]]), moveEnd: ph('moveEnd', [[0, 330, 1.45]]), help: ph('help', [[0, 300, 1.7], [2.4, 560, 1.3]]), ai: ph('ai', [[0, 360, 1.7]]), restore: ph('restore', [[0, 330, 1.6]]), card: ph('card', [[0, 340, 1.35], [2.2, 400, 1.35]]),
  // the coach
  coachOpen: open([{ s: 'c_week', at: 0 }, { s: 'c_accepted', at: 2.4, cut: 1, to: [240, 0, 1000, 600] }], { tilt: 34 }),
  invite: duo('join', .9, [{ s: 'c_link', at: 0, to: [40, 300, 960, 440], ring: [45, 460, 926, 48, .3] }, { s: 'c_link', at: 2.2, to: [100, 130, 920, 260], tap: [163, 255, 2.8] }, { s: 'c_accepted', at: 2.95, to: [100, 40, 920, 260], ring: [24, 172, 968, 40, 3.1] }], { skip: .3 }),
  coachPlan: duo('coachWeight', 1.4, [{ s: 'c_plan0', at: 0, to: [20, 90, 980, 520], v: [430, 150, 560, 330] }, { s: 'c_plan1', at: .9, to: [20, 90, 980, 520], v: [430, 150, 560, 330], wipe: [50, 180, 930, 90, 1.1] }, { s: 'c_plan1', at: 3.6, to: [300, 340, 720, 250], v: [460, 360, 540, 250], ring: [468, 394, 204, 152, 3.9] }], { vy: 330 }),
  checkin: ph('checkin', [[0, 300, 1.45], [1, 380, 1.45]]),
  planned: web([{ s: 'c_checkin', at: 0, to: [20, 20, 960, 560], v: [440, 80, 560, 500] }, { s: 'c_checkin', at: 1, to: [330, 110, 680, 330], v: [480, 120, 510, 460], ring: [560, 238, 412, 28, 1.3] }, { s: 'c_checkin', at: 2.6, to: [20, 90, 980, 460], v: [20, 100, 510, 440], ring: [112, 170, 122, 62, 2.9] }]),
  reply: duo('reply', .4, [{ s: 'c_reply', at: 0, to: [440, 330, 560, 330], tap: [921, 596, 1.2] }, { s: 'c_replied', at: 1.4, to: [440, 330, 560, 330], ring: [706, 478, 268, 50, 1.6] }]),
  chat: duo('chat', 0, [{ s: 'c_msg0', at: 0, to: [20, 330, 980, 410], v: [380, 380, 620, 280] }, { s: 'c_msg1', at: 1.3, to: [20, 330, 980, 410], v: [20, 440, 620, 290], ring: [45, 612, 210, 115, 1.5] }], { sync: 1, vy: 600 }),
  week: web([{ s: 'c_week', at: 0, to: [20, 130, 980, 500], v: [440, 90, 560, 560], ring: [24, 545, 968, 58, .4] }]),
  fees: duo('fee', .3, [{ s: 'c_fee0', at: 0, to: [330, 10, 560, 730], v: [380, 20, 480, 240], tap: [450, 720, 1.4] }, { s: 'c_fee1', at: 1.6, to: [20, 290, 980, 420], v: [20, 440, 500, 230], ring: [45, 464, 458, 125, 1.9] }], { vy: 430 }),
  // the gym
  gymOpen: open([{ s: 'g_members', at: 0 }], { tilt: 34 }),
  excel: root => { const f = web([{ s: 'g_add0', at: 0, to: [150, 150, 860, 500], v: [330, 200, 680, 500] }, { s: 'g_add1', at: 1.6, to: [150, 60, 860, 500], v: [330, 60, 680, 480], tap: [876, 502, 2.6] }, { s: 'g_add2', at: 2.8, to: [150, 40, 860, 600], v: [330, 0, 680, 480] }, { s: 'g_codes', at: 4, to: [150, 60, 860, 640], v: [330, 60, 680, 560] }])(root), n = el('<div class="file"><b>X</b>members.xlsx</div>', root), at = VT ? [330, 900] : [700, 640]; return (u, d) => { f(u, d); const k = eio(P(u, .35, .75)), o = P(u, 1.2, .25); n.style.transform = `translate(${lerp(at[0] - 500, at[0], k)}px,${lerp(-200, at[1], k)}px) rotate(${(1 - k) * -14}deg) scale(${1 - .5 * o})`; n.style.opacity = 1 - o; }; },
  cards: duo('joined', .9, [{ s: 'g_cards', at: 0, to: [0, 0, 794, 560] }, { s: 'g_status0', at: 3.4, cut: 1, to: [330, 330, 670, 290], v: [440, 460, 560, 200], ring: [25, 531, 966, 69, 3.6] }, { s: 'g_status1', at: 4.5, to: [330, 330, 670, 290], v: [440, 330, 560, 200], ring: [25, 381, 966, 73, 4.7] }], { sync: 1 }),
  template: duo('planNew', .2, [{ s: 'g_tpl0', at: 0, to: [340, 330, 660, 330], v: [560, 350, 440, 200], tap: [712, 442, .7] }, { s: 'g_tpl1', at: 1.1, to: [380, 70, 500, 590], v: [390, 400, 460, 230], tap: [474, 598, 1.9] }, { s: 'g_tpl2', at: 2.1, to: [380, 70, 500, 590], v: [390, 350, 460, 230] }], { sync: 1, vy: 560 }),
  exercises: duo('gymSteps', 2.5, [{ s: 'g_ex0', at: 0, to: [380, 40, 470, 680], v: [390, 60, 450, 230], tap: [477, 646, 1.4] }, { s: 'g_ex1', at: 1.7, to: [380, 200, 640, 400], v: [430, 210, 560, 280], tap: [884, 581, 2.5] }, { s: 'g_ex2', snd: 'pop', at: 3.4, to: [20, 130, 980, 560], v: [440, 200, 560, 260] }], { sync: 1, vy: 430 }),
  progress: web([{ s: 'g_prog0', at: 0, to: [20, 50, 980, 480], v: [440, 90, 560, 560] }, { s: 'g_prog0', at: 1.2, to: [300, 460, 700, 280], v: [330, 440, 660, 300] }, { s: 'g_prog1', at: 2.4, to: [280, 20, 740, 348], v: [617, 0, 379, 366] }, { s: 'g_prog2', at: 4, to: [20, 60, 980, 440], v: [420, 60, 580, 440], ring: [46, 128, 924, 89, 4.4] }]),
  staff: web([{ s: 'g_staff', at: 0, to: [20, 90, 980, 560], v: [440, 80, 560, 580], ring: [560, 300, 412, 60, .8] }, { s: 'g_staff', at: 2, to: [300, 250, 700, 380], v: [440, 260, 560, 400], ring: [560, 428, 412, 60, 2.2] }]),
  colour: duo('gymColour', 0, [['navy', 667, 0], ['orange', 891, 1.5], ['purple', 723, 2.75]].map(([k, x, at]) => ({ s: `g_col_${k}`, at, to: [560, 90, 440, 480], v: [560, 100, 440, 220], tap: [x, 244, at + .1] })), { sync: 1 }),
  news: duo('news', 0, [{ s: 'g_ann0', at: 0, to: [220, 60, 780, 640], v: [500, 230, 500, 240] }, { s: 'g_ann1', at: .8, to: [360, 250, 520, 240], v: [360, 250, 520, 240], tap: [476, 408, 1.4] }], { sync: 1 }),
  // Azm Desk
  deskOpen: open([{ s: 'd_ready', at: 0 }], { ...DK, tilt: 34 }),
  scan: web([{ s: 'd_ready', at: 0, v: [330, 100, 930, 480] }, { s: 'd_ok', snd: 'ok', at: .7, to: [300, 110, 1000, 480], v: [620, 220, 660, 320], ring: [336, 234, 922, 333, .8] }, { s: 'd_no', snd: 'no', at: 3, to: [300, 110, 1000, 480], v: [620, 220, 660, 320], ring: [336, 234, 922, 333, 3.1] }], DK),
  sell: web([{ s: 'd_sell', at: 0, v: [10, 130, 560, 420], ring: [16, 218, 360, 223, .4] }, { s: 'd_till', snd: 'pop', at: 1.5, cut: 1, v: [10, 60, 620, 620], ring: [30, 455, 330, 46, 1.8] }, { s: 'd_exp', snd: 'pop', at: 2.75, cut: 1, v: [20, 90, 600, 480], ring: [37, 454, 298, 52, 3] }], DK),
  cash: web([{ s: 'd_cash0', at: 0, to: [10, 90, 1260, 480], v: [10, 150, 640, 420] }, { s: 'd_cash1', at: 1.2, to: [10, 90, 1260, 480], v: [10, 150, 640, 420], wipe: [36, 240, 571, 160, .4] }, { s: 'd_cash1', at: 2, to: [10, 160, 700, 380], v: [10, 170, 640, 380], ring: [36, 325, 571, 64, 2.1] }], DK),
  debts: web([{ s: 'd_debt', at: 0, to: [350, 160, 680, 440], v: [430, 180, 510, 410] }, { s: 'd_backup', at: 2, cut: 1, to: [0, 70, 1290, 620], v: [420, 90, 860, 480] }], DK),
  follow: web([{ s: 'd_fu0', at: 0, to: [0, 60, 1290, 420], v: [10, 270, 600, 200] }, { s: 'd_fu0', at: .6, to: [0, 200, 800, 300], v: [10, 270, 560, 200], tap: [265, 359, 1.4] }, { s: 'd_fu1', at: 1.7, to: [0, 60, 1290, 420], v: [600, 60, 680, 320] }], DK),
  gone: web([{ s: 'd_gone', at: 0, to: [0, 130, 1290, 400], ring: [690, 330, 160, 66, .4] }], DK),
  request: duo('renew', 0, [{ s: 'd_req', at: 0, to: [0, 60, 1290, 700], v: [700, 190, 580, 240] }, { s: 'd_req', at: 1.6, to: [0, 180, 460, 580], v: [10, 500, 440, 250], tap: [379, 718, 2.6] }], { ...DK, sync: 1 }),
  alerts: web([{ s: 'o_alerts', at: 0, to: [220, 390, 780, 340], v: [430, 400, 570, 330], ring: [240, 418, 740, 116, .5] }]),
  ownerWeek: web([{ s: 'o_week', at: 0, to: [20, 100, 980, 400], v: [440, 90, 560, 430] }]),
};

// ---------- one screen at a time: the whole page as people see it, then the part that matters rises out of it, uncropped ----------
// shots [{ s, at }]; lifts [{ at, r: [x, y, w, h] on the page, rv: the same for a tall film, s: another page, live: follow the shots, a: { x, y, w, h } its place in a wide film, keep }]
function fullVis(root, shots, lifts, { bar = 'لوحة عزم' } = {}) {
  const size = s => SIZE[s] || SIZE[s[0]], [iw, ih] = size(shots[0].s), w = VT ? 1000 : 1300, z = w / iw, h = ih * z + 38, x = (W0 - w) / 2, y = VT ? 640 : Math.max(236, 1040 - h);
  const n = el(`<div class="win" style="left:${x}px;top:${y}px;width:${w}px;height:${h}px"><div class="bz"><i></i><i></i><i></i><span style="margin-inline-start:12px;font-family:Cairo,Inter">${bar}</span></div><div class="vw"></div></div>`, root), vw = $('.vw', n);
  const im = shots.map(s => el(`<img src="img/web/${s.s}.jpg" style="position:absolute;inset:0;width:100%;height:100%">`, vw)), dim = el('<div style="position:absolute;inset:0;background:#030806"></div>', vw);
  const all = VT ? { x: 540, y: 1010, w: 1000, h: 1000 } : { x: 960, y: 640, w: 1560, h: 780 };
  const up = lifts.map(l => { const r = (VT && l.rv) || l.r, [a, b, c, d] = r, area = (!VT && l.a) || all, m = Math.min(area.w / c, area.h / d, VT ? 2.6 : 2.2), own = l.live ? shots : [{ s: l.s || shots.filter(q => q.at <= l.at).pop().s, at: 0 }], far = l.s && size(l.s)[0] !== iw; return { ...l, r, m, area, far, own, n: el(`<div class="lift" style="width:${c}px;height:${d}px">${own.map(o => `<img src="img/web/${o.s}.jpg" style="width:${size(o.s)[0]}px;height:${size(o.s)[1]}px;left:${-a}px;top:${-b}px">`).join('')}</div>`, root) }; });
  up.forEach(l => { l.im = $$('img', l.n); });
  return u => {
    cue('far', 0, u); shots.forEach(s => { if (s.snd) cue(s.snd, s.at, u); });
    const e = eo5(P(u, 0, .45)); n.style.transform = `translateY(${(1 - e) * 260}px) scale(${.92 + .08 * e + .008 * u})`; im.forEach((q, i) => { q.style.opacity = u >= shots[i].at ? 1 : 0; });
    let any = 0; up.forEach((l, i) => { const nx = up[i + 1], k = back(P(u, l.at, .42)), out = nx && (VT || !l.keep) ? P(u, nx.at, .12) : 0, [a, b, c, d] = l.r, on = u >= l.at && out < 1; l.n.style.display = on ? 'block' : 'none'; if (!on) return; any = Math.max(any, P(u, l.at, .3)); cue('pop', l.at, u); l.im.forEach((q, j) => { q.style.opacity = u >= l.own[j].at ? 1 : 0; });
      const s = lerp(l.far ? l.m * .5 : z, l.m, k) * (1 + .012 * (u - l.at)), px = lerp(l.far ? l.area.x : x + (a + c / 2) * z, l.area.x, k), py = lerp(l.far ? l.area.y + 200 : y + 38 + (b + d / 2) * z, l.area.y, k); l.n.style.opacity = 1 - out; l.n.style.transform = `translate(${px - c * s / 2}px,${py - d * s / 2}px) scale(${s})`; });
    dim.style.opacity = .62 * any;
  };
}
const full = (shots, lifts, o) => r => fullVis(r, shots, lifts, o), third = i => ({ x: [1478, 960, 442][i], y: 640, w: 470, h: 700 });
Object.assign(PIC, {
  xLink: full([{ s: 'c_accepted', at: 0 }], [{ at: .6, r: [24, 232, 972, 508] }, { at: 1.9, s: 'c_link', r: [10, 165, 985, 135] }]),
  xCPlan: full([{ s: 'c_plan1', at: 0 }], [{ at: .6, r: [28, 73, 952, 316] }]),
  xReply: full([{ s: 'c_checkin', at: 0 }], [{ at: .5, r: [20, 86, 976, 474] }, { at: 1.8, s: 'c_replied', r: [430, 482, 555, 140] }]),
  xWeek: full([{ s: 'c_week', at: 0 }], [{ at: .7, r: [22, 110, 976, 505] }]),
  xFees: full([{ s: 'c_fee0', at: 0 }, { s: 'c_fee1', at: 1.6 }], [{ at: .5, r: [390, 14, 458, 712] }, { at: 1.7, r: [18, 368, 980, 290] }]),
  xExcel: r => { const f = fullVis(r, [{ s: 'g_add1', at: 0 }, { s: 'g_codes', at: 1.1 }], [{ at: 1.2, r: [172, 40, 820, 491] }]), n = el('<div class="file"><b>X</b>members.xlsx</div>', r), [x, y] = VT ? [330, 900] : [800, 620]; return u => { f(u); const k = eio(P(u, .1, .5)), o = P(u, .8, .25); n.style.transform = `translate(${lerp(x - 500, x, k)}px,${lerp(-200, y, k)}px) rotate(${(1 - k) * -14}deg) scale(${1 - .5 * o})`; n.style.opacity = 1 - o; }; },
  xCards: full([{ s: 'g_codes', at: 0 }], [{ at: .4, s: 'g_cards', r: [0, 0, 794, 560] }]),
  xTpl: full([{ s: 'g_tpl2', at: 0 }], [{ at: .7, r: [391, 112, 459, 527] }]),
  xProg: full([{ s: 'g_prog0', at: 0 }, { s: 'g_prog1', at: 1.6 }], [{ at: .5, r: [30, 170, 950, 250] }, { at: 1.7, r: [20, 105, 975, 320] }]),
  xTeam: full([{ s: 'g_ex2', at: 0 }, { s: 'g_staff', at: 1.4 }], [{ at: .4, r: [24, 176, 976, 325] }, { at: 1.5, r: [470, 255, 525, 222] }]),
  xCol: full([{ s: 'g_col_navy', at: 0 }, { s: 'g_col_orange', at: 1, snd: 'tap' }, { s: 'g_col_purple', at: 1.5, snd: 'tap' }], [{ at: .4, live: 1, r: [512, 190, 468, 335] }]),
  xScan: full([{ s: 'd_ready', at: 0 }, { s: 'd_ok', at: .9, snd: 'ok' }, { s: 'd_no', at: 2.45, snd: 'no' }], [{ at: 1, r: [336, 234, 922, 333] }, { at: 2.5, r: [336, 234, 922, 333] }], DK),
  xSell: full([{ s: 'd_sell', at: 0 }, { s: 'd_till', at: 1.05 }, { s: 'd_exp', at: 1.8 }], [{ at: .3, r: [12, 214, 368, 300], a: third(0), keep: 1 }, { at: 1.1, r: [14, 80, 344, 440], a: third(1), keep: 1 }, { at: 1.85, r: [14, 80, 345, 440], a: third(2), keep: 1 }], DK),
  xCash: full([{ s: 'd_cash1', at: 0 }], [{ at: .6, r: [14, 160, 612, 425] }], DK),
  xSafe: full([{ s: 'd_backup', at: 0 }], [{ at: .5, r: [20, 172, 1232, 190], rv: [845, 172, 405, 190] }], DK),
  xFollow: full([{ s: 'd_fu0', at: 0 }, { s: 'd_fu1', at: 1.6, snd: 'tap' }], [{ at: .6, r: [15, 291, 1235, 150], rv: [15, 291, 640, 150] }, { at: 1.7, r: [385, 66, 885, 158] }], DK),
  xReq: full([{ s: 'd_req', at: 0 }], [{ at: .4, r: [12, 236, 420, 516] }], DK),
  xAlerts: full([{ s: 'o_alerts', at: 0 }], [{ at: .4, r: [220, 408, 780, 268] }]),
  xOwner: full([{ s: 'o_week', at: 0 }], [{ at: .5, r: [20, 95, 980, 500] }]),
  pWeight: ph('coachWeight', [[0, 436, 1.13], [1.2, 330, 1.6]]), pChat: ph('chat', [[0, 560, 1.5]]), pJoined: ph('joined', [[0, 330, 1.4]]), pPlan: ph('planNew', [[0, 560, 1.5]]), pColour: ph('gymColour', [[0, 436, 1.13]]), pNews: ph('news', [[0, 330, 1.4]]), pRenew: ph('renew', [[0, 480, 1.35]]),
});
