// The 16 s intro. ?v=a: "the number" (locked camera, full-screen cuts).
// ?v=b: "the mind" (camera pulls back, numbers orbit, the four memories are thrown on a table).
const V = new URLSearchParams(location.search).get('v') || 'a';
const W = 1920, H = 1080;
const cv = $('#cv'), g = cv.getContext('2d'), fx = $('#fx'), gx = fx.getContext('2d');
const HIT = [.5, 1, 1.5];
const bump = (t, at, d) => (t < at || t > at + d ? 0 : Math.pow(1 - (t - at) / d, 2));

// dust and sparks: same seed, same frame
const R0 = rng(11);
const dust = HIT.flatMap((h, i) => Array.from({ length: 70 }, () => ({ h, s: R0() < .5 ? -1 : 1, a: R0() * 6.283, v: 120 + R0() * 620, r: 1.5 + R0() * 4.5, l: .5 + R0() * .9, i, sp: R0() < .3 })));
const motes = Array.from({ length: 60 }, () => ({ x: R0() * W, y: R0() * H, r: .8 + R0() * 2, v: 8 + R0() * 26, a: .08 + R0() * .22 }));

function bgLight(k, y = 520) {
  const r = g.createRadialGradient(W / 2, y, 0, W / 2, y, 980);
  r.addColorStop(0, `rgba(22,101,52,${.55 * k})`); r.addColorStop(.5, `rgba(11,59,36,${.34 * k})`); r.addColorStop(1, 'rgba(0,0,0,0)');
  g.fillStyle = r; g.fillRect(0, 0, W, H);
}

const SCR_A = [[4.6, '60'], [4.95, '65'], [5.2, '62.5'], [5.4, '55'], [5.6, '60'], [5.8, '57.5'], [6.1, '65'], [6.5, '57.5']];
tick(t => { // ---------- 0–9: the bar ----------
  show(cv, t < 9); if (t >= 9) return;
  g.setTransform(1, 0, 0, 1, 0, 0); g.globalAlpha = 1; g.fillStyle = '#000'; g.fillRect(0, 0, W, H);
  if (t >= 7) return;
  let shx = 0, shy = 0;
  for (const h of HIT) { const e = bump(t, h, .3); shx += e * 13 * Math.sin((t - h) * 95); shy += e * 20 * Math.cos((t - h) * 80); }
  { const e = bump(t, 3.5, .3); shy += e * 16 * Math.cos((t - 3.5) * 80); }
  const beat = Math.max(...[0, .5, 1, 1.5, 2, 2.5, 3, 3.5].map(b => bump(t, b, .42)));
  const live = t < 4 ? 1 : 0;
  const froze = P(t, 4, .5);
  bgLight(lerp(.35, .9, P(t, 0, 1.6)) + .35 * beat - .55 * froze, 560);
  const ft = Math.min(t, 4); // hard freeze: the bar's clock stops at 4.0
  let dist = 1950 - 60 * ft + (ft < 2 ? 0 : -140 * eo(P(ft, 2, .5))) - 60 * HIT.reduce((s, h) => s + bump(ft, h, .35), 0);
  let yaw = .20 - .075 * ft, pitch = -.10, y = 640;
  if (V === 'b' && t > 4) { const k = eio(P(t, 4.25, 2.6)); dist += 2100 * k; yaw += .25 * k; pitch -= .10 * k; y = lerp(640, 610, k); }
  if (V === 'a' && t > 4) { dist -= 70 * P(t, 4, 3); }
  const cam = camera({ yaw, pitch, dist, x: W / 2 + shx, y: y + shy });
  const plates = HIT.map((h, i) => {
    const st = h - .5, k = P(t, st, .5), off = (i ? 1500 : 640) * (1 - Math.pow(k, 1.7)) * (t < h ? 1 : 0);
    const reb = t >= h ? 26 * bump(t, h, .22) * Math.abs(Math.sin((t - h) * 34)) : 0;
    return { off: off + reb, a: t >= st ? 1 : 0, v: t < h ? (i ? 1500 : 640) * 1.7 * Math.pow(k, .7) / .5 / 30 : 0, lit: bump(t, h, .3) * .8 };
  });
  g.globalAlpha = 1;
  barbell(g, cam, plates, .1 * beat);
  // small light flash behind each slam (two glows, under a quarter of the screen)
  g.globalCompositeOperation = 'lighter';
  HIT.forEach((h, i) => { const e = bump(t, h, .22); if (!e) return; for (const d of [-1, 1]) { const [X, Y] = cam(d * plateX(i), 0, 0); const r = g.createRadialGradient(X, Y, 0, X, Y, 270); r.addColorStop(0, `rgba(187,247,208,${.75 * e})`); r.addColorStop(.4, `rgba(34,197,94,${.35 * e})`); r.addColorStop(1, 'rgba(34,197,94,0)'); g.fillStyle = r; g.fillRect(X - 270, Y - 270, 540, 540); } });
  for (const p of dust) {
    const u = ft - p.h; if (u < 0 || u > p.l) continue;
    const [X, Y] = cam(p.s * (plateX(p.i) - 20), 0, 0), k = 1 - Math.exp(-u * 3.2);
    const px = X + Math.cos(p.a) * p.v * k * .75, py = Y + Math.sin(p.a) * p.v * k * .75 + 260 * u * u, al = (1 - u / p.l) * (p.sp ? .95 : .35);
    g.fillStyle = p.sp ? `rgba(134,239,172,${al})` : `rgba(220,235,226,${al})`; g.beginPath(); g.arc(px, py, p.r * (p.sp ? .7 : 1.4), 0, 7); g.fill();
  }
  for (const m of motes) { g.fillStyle = `rgba(200,230,212,${m.a})`; g.beginPath(); g.arc(m.x, (m.y - m.v * ft + H) % H, m.r, 0, 7); g.fill(); }
  g.globalCompositeOperation = 'source-over';
  if (t >= 2) { g.fillStyle = `rgba(0,0,0,${t < 4 ? .52 * P(t, 2, .2) : lerp(.52, .44, froze)})`; g.fillRect(0, 0, W, H); }
  if (t >= 2 && t < 3.5) { // rest ring runs out
    const k = clamp((3.5 - t) / 1.5), cx = W / 2 + shx, cyy = 520 + shy;
    g.lineWidth = 26; g.lineCap = 'round'; g.strokeStyle = 'rgba(255,255,255,.12)'; g.beginPath(); g.arc(cx, cyy, 350, 0, 7); g.stroke();
    if (k > .002) { g.strokeStyle = '#22C55E'; g.beginPath(); g.arc(cx, cyy, 350, -Math.PI / 2, -Math.PI / 2 - k * Math.PI * 2, true); g.stroke(); }
  }
  if (froze) { g.globalCompositeOperation = 'saturation'; g.fillStyle = `rgba(128,128,128,${froze})`; g.fillRect(0, 0, W, H); g.globalCompositeOperation = 'source-over'; }
});

// ---------- 0–7: words ----------
const words = $('#words');
const big = (txt, a, b, css = '') => { const n = el(`<div class="big" style="${css}">${txt}</div>`, words); tick(t => { const on = t >= a - .001 && t < b - .001; show(n, on); if (on) n.style.transform = `translateX(-50%) scale(${1 + .22 * bump(t, a, .16)})`; }); return n; };
const kg = s => `<span class="n">${s}</span>`;
big(kg(20), .5, 1, 'top:90px'); big(kg(40), 1, 1.5, 'top:90px'); big(`${kg(60)} <small>كجم</small>`, 1.5, 2, 'top:90px');
big(kg(3), 2, 2.5, 'top:270px;font-size:430px'); big(kg(2), 2.5, 3, 'top:270px;font-size:430px'); big(kg(1), 3, 3.5, 'top:270px;font-size:430px');
const dorak = big('دورك<span class="green">.</span>', 3.5, 4.45, 'top:230px;font-size:440px');
tick(t => { if (t > 4) { dorak.style.opacity = 1 - P(t, 4.2, .25); dorak.style.filter = `grayscale(${P(t, 4, .1)})`; } });

if (V === 'a') {
  const q = el('<div class="ask" style="top:110px"><span>بس..</span> <span>كنت بشيل</span> <span class="green">كام؟</span></div>', words);
  tick(t => { show(q, t >= 4.45 && t < 7); [...q.children].forEach((c, i) => { const k = eo(P(t, 4.5 + i * .3, .45)); c.style.opacity = k; c.style.transform = `translateY(${(1 - k) * 50}px)`; }); });
  const reel = el('<div class="reel"></div>', words), items = SCR_A.map(([, v]) => el(`<div class="n">${v}</div>`, reel)), mark = el('<div class="qm green">؟</div>', words);
  tick(t => {
    show(reel, t >= 4.55 && t < 7); show(mark, t >= 4.55 && t < 7);
    let i = SCR_A.findLastIndex(([a]) => t >= a); if (i < 0) i = 0;
    items.forEach((n, j) => { const k = eio(P(t, SCR_A[i][0], .17)), y = j === i ? (1 - k) * 420 : j === i - 1 ? -k * 420 : 999; show(n, reel.style.visibility === 'visible' && Math.abs(y) < 419); n.style.transform = `translateY(${y}px)`; n.style.filter = k < 1 && k > 0 ? `blur(${10 * Math.sin(k * Math.PI)}px)` : 'none'; });
    mark.style.transform = `rotate(${Math.sin(t * 7) * 5}deg) scale(${1 + .06 * Math.sin(t * 6.283)})`;
  });
} else {
  const q = el('<div class="ask" style="top:395px;font-size:176px"><span>بس..</span> <span>كنت بشيل</span> <span class="green">كام؟</span></div>', words);
  const cloud = [['60', 250, 210, .95], ['57.5', 640, 120, .7], ['65', 1010, 225, 1.15], ['62.5', 1390, 115, .75], ['55', 1730, 235, 1], ['67.5', 300, 850, 1.1], ['60', 700, 965, .7], ['57.5', 1080, 850, 1.2], ['52.5', 1420, 970, .7], ['65', 1720, 840, 1.05]]
    .map(([v, x, y, z], i) => ({ x, y, z, o: [2, 5, 1, 8, 4, 7, 3, 6, 0, 9][i], n: el(`<div class="fl"><span class="n">${v}</span>؟</div>`, words) }));
  tick(t => {
    show(q, t >= 4.45 && t < 7); [...q.children].forEach((c, i) => { const k = eo(P(t, 4.5 + i * .3, .5)); c.style.opacity = k; c.style.filter = `blur(${(1 - k) * 14}px)`; c.style.transform = `scale(${lerp(1.3, 1, k)})`; });
    cloud.forEach((c, i) => {
      const k = eo(P(t, 4.5 + c.o * .07, .6)), on = t >= 4.5 && t < 7; show(c.n, on); if (!on) return;
      const x = lerp(960, c.x, k) + Math.sin(t * .9 + i) * 16, y = lerp(540, c.y, k) + Math.cos(t * 1.1 + i * 2) * 14;
      const hot = t > 5 && Math.floor((t - 5) / .5) === c.o;
      c.n.style.transform = `translate(${x}px,${y}px) translate(-50%,-50%) scale(${c.z * (hot ? 1.12 : 1)})`; c.n.style.opacity = k * (hot ? 1 : .2 + c.z * .28); c.n.style.color = hot ? '#4ADE80' : '#F2F7F3'; c.n.style.filter = `blur(${hot ? 0 : Math.abs(c.z - .95) * 5}px)`;
    });
  });
}

// ---------- 7–9: four memories, crossed out ----------
const ink = (d, w = 7, c = '#1d2a55') => `<path d="${d}" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round"/>`;
const hand = (x, y, s, sz = 90, rot = 0, c = '#1d2a55') => `<text x="${x}" y="${y}" transform="rotate(${rot} ${x} ${y})" font-family="Inter" font-weight="600" font-style="italic" font-size="${sz}" fill="${c}" direction="ltr">${s}</text>`;
function crumple() { // a jittered mesh with flat-shaded folds, like paper that was balled up
  const r = rng(41), nx = 9, ny = 8, pt = [], out = [];
  for (let j = 0; j <= ny; j++) for (let i = 0; i <= nx; i++) { const e = i % nx && j % ny; pt.push([330 + i * 140 + (r() - .5) * (e ? 120 : 46), 30 + j * 126 + (r() - .5) * (e ? 110 : 46), r() * 62]); }
  const tri = (a, b, c) => {
    const u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]], v = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
    let n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]];
    const l = Math.hypot(...n) * Math.sign(n[2] || 1); n = n.map(q => q / l);
    const k = clamp(n[0] * -.45 + n[1] * -.5 + n[2] * .74, .25, 1), q = [226, 222, 208].map(w => Math.round(w * (.42 + .56 * k)));
    out.push(`<path d="M${a[0]} ${a[1]}L${b[0]} ${b[1]} ${c[0]} ${c[1]}Z" fill="rgb(${q})" stroke="rgb(${q})" stroke-width="1.5"/>`);
  };
  for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) {
    const a = pt[j * (nx + 1) + i], b = pt[j * (nx + 1) + i + 1], c = pt[(j + 1) * (nx + 1) + i], d = pt[(j + 1) * (nx + 1) + i + 1];
    if (r() < .5) { tri(a, b, c); tri(b, d, c); } else { tri(a, b, d); tri(a, d, c); }
  }
  return out.join('');
}
const PROPS = [
  // 1. crumpled notebook page
  `<svg viewBox="0 0 1920 1080"><defs><filter id="wob"><feTurbulence baseFrequency=".012" numOctaves="2" seed="3"/><feDisplacementMap in="SourceGraphic" scale="14"/></filter></defs>
   <rect width="1920" height="1080" fill="#0b0f0d"/><g transform="rotate(-5 960 540)">${crumple()}
   <g filter="url(#wob)"><g stroke="#7d93b4" stroke-width="2.500" opacity=".6">${[200, 310, 420, 530, 640, 750, 860, 960].map(y => `<path d="M350 ${y}H1575"/>`).join('')}</g><path d="M1430 50V1030" stroke="#b9606a" stroke-width="3" opacity=".6"/>
   ${hand(560, 290, '60 × 10', 120, -3)}${hand(600, 505, '65 × 8 ?', 120, 2)}${ink('M560 480C700 455 900 500 1110 462M570 505C760 470 930 520 1100 490')}${hand(520, 728, '57.5 ??', 130, -4)}${ink('M990 690c60-60 140-10 90 50s-140 20-90-60', 7)}${hand(690, 930, '10, 9, 7', 100, 3)}</g></g></svg>`,
  // 2. a chat with yourself (neutral, no real app's look)
  `<svg viewBox="0 0 1920 1080"><rect width="1920" height="1080" fill="#15171f"/><rect x="520" y="-60" width="880" height="1200" rx="70" fill="#20232e" stroke="#4b5064" stroke-width="6"/><circle cx="960" cy="92" r="46" fill="#4b5064"/><circle cx="960" cy="78" r="16" fill="#aab0c4"/><path d="M930 118a30 24 0 0 1 60 0" fill="#aab0c4"/>
   ${[[180, 420, '60 × 10', 0], [345, 330, '60 × 8', 0], [510, 250, '65 ?', 1], [675, 480, '57.5 × 12', 0], [840, 210, '? ?', 1]].map(([y, w, s, k]) => `<rect x="${1340 - w}" y="${y}" width="${w}" height="124" rx="40" fill="${k ? '#6d6a9c' : '#4a5a86'}"/><text x="${1340 - w / 2}" y="${y + 84}" text-anchor="middle" font-family="Inter" font-weight="700" font-size="66" fill="#e6e9f4" direction="ltr">${s}</text>`).join('')}</svg>`,
  // 3. a photo of a whiteboard
  `<svg viewBox="0 0 1920 1080"><defs><linearGradient id="wb" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#b9c1c0"/><stop offset=".5" stop-color="#d2d8d6"/><stop offset="1" stop-color="#99a2a0"/></linearGradient><filter id="wob2"><feTurbulence baseFrequency=".01" numOctaves="2" seed="9"/><feDisplacementMap in="SourceGraphic" scale="12"/></filter></defs><rect width="1920" height="1080" fill="#1c2222"/>
   <g transform="rotate(3 960 540)"><rect x="210" y="90" width="1500" height="900" rx="16" fill="#6b7472"/><rect x="236" y="116" width="1448" height="848" rx="6" fill="url(#wb)"/><path d="M300 116L620 116 330 964 236 964 236 300Z" fill="#fff" opacity=".18"/><g filter="url(#wob2)">
   ${ink('M330 330H1590M330 540H1590M330 740H1590M760 170V910M1180 170V910', 6, '#4a5553')}${hand(850, 280, '5×5', 110, 0, '#8c2f36')}${hand(1270, 280, '80%', 100, 0, '#8c2f36')}${hand(830, 480, '60', 130, -2, '#1f3f80')}${hand(1260, 480, '62.5', 120, 2, '#1f3f80')}${hand(830, 690, '65', 130, 2, '#1f3f80')}${ink('M820 650C900 620 960 690 1040 640M815 670C900 650 980 700 1050 660', 9, '#1f3f80')}${hand(1290, 690, '?', 150, 6, '#1f3f80')}${hand(830, 890, '57.5', 120, -2, '#1f3f80')}
   ${ink('M420 440h200M440 400v80M600 400v80M455 640h170M440 610v60M640 610v60M430 850c60-60 130-60 190 0', 9, '#2b3331')}</g></g></svg>`,
  // 4. the blank stare at the rack
  `<svg viewBox="0 0 1920 1080"><defs><radialGradient id="spot" cx=".5" cy=".3" r=".75"><stop offset="0" stop-color="#4a5d53"/><stop offset="1" stop-color="#0d1411"/></radialGradient><linearGradient id="db" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#9fb0a7"/><stop offset=".4" stop-color="#46544c"/><stop offset="1" stop-color="#1b2420"/></linearGradient><linearGradient id="man" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#5d6c64"/><stop offset=".3" stop-color="#18211c"/><stop offset="1" stop-color="#0a0f0c"/></linearGradient></defs><rect width="1920" height="1080" fill="url(#spot)"/>
   ${[300, 520, 740].map((y, k) => `<rect x="120" y="${y + 92}" width="1680" height="26" rx="6" fill="#2a3630"/><rect x="120" y="${y + 92}" width="1680" height="6" fill="#81948a"/>` + Array.from({ length: 7 }, (_, i) => { const x = 170 + i * 236, s = 58 + k * 9; return `<rect x="${x + 40}" y="${y + 46 - 9}" width="110" height="18" fill="#a9b8af"/>` + [0, 134].map(o => `<rect x="${x + o}" y="${y + 88 - s * 1.3}" width="62" height="${s * 1.3}" rx="16" fill="url(#db)"/>`).join(''); }).join('')).join('')}
   <path d="M150 260V1080M1770 260V1080" stroke="#56675e" stroke-width="30"/>
   <g fill="url(#man)" stroke="#8fa298" stroke-width="4"><path d="M720 1100C700 900 690 760 700 660C706 585 780 560 880 540L890 490H1030L1040 540C1140 560 1214 585 1220 660C1230 760 1220 900 1200 1100Z"/><path d="M705 660C650 740 640 900 650 1100H742C742 950 748 840 760 760ZM1215 660C1270 740 1280 900 1270 1100H1178C1178 950 1172 840 1160 760Z"/><ellipse cx="960" cy="400" rx="92" ry="112"/></g><path d="M960 590V900M850 660C900 690 930 690 950 670M1070 660C1020 690 990 690 970 670" stroke="#56675e" stroke-width="5" fill="none" opacity=".7"/>
   <text x="960" y="228" text-anchor="middle" font-family="Cairo" font-weight="800" font-size="230" fill="#e8f0eb">؟</text></svg>`,
];
const STR = [['M250 900C600 700 1200 420 1690 170', 'M280 210C700 420 1300 700 1650 910'], ['M430 930C760 700 1120 430 1500 150', 'M440 170C760 420 1150 660 1490 930'], ['M260 930C700 690 1230 420 1680 160', 'M270 190C720 420 1240 690 1670 920'], ['M280 910C700 690 1200 420 1660 170', 'M270 200C700 430 1230 690 1650 900']];
const mem = $('#mem');
const brush = (d, i) => `<path class="stk" pathLength="1" d="${d}" stroke="#0c5a2c" stroke-width="62" opacity=".55"/><path class="stk" pathLength="1" d="${d}" stroke="#22C55E" stroke-width="46"/><path class="stk" pathLength="1" d="${d}" stroke="#86EFAC" stroke-width="9" transform="translate(-4 -12)" opacity=".8"/>`;
const setStroke = (nodes, k) => nodes.forEach(p => { p.style.strokeDasharray = '1 2'; p.style.strokeDashoffset = 1 - k; p.style.visibility = k > 0 ? 'inherit' : 'hidden'; });
if (V === 'a') {
  PROPS.forEach((p, i) => {
    const n = el(`<div class="mem">${p}<svg viewBox="0 0 1920 1080">${STR[i].map(s => `<g>${brush(s)}</g>`).join('')}</svg></div>`, mem), s = [...n.lastElementChild.children], a = 7 + i * .5;
    tick(t => { const on = t >= a && t < a + .5; show(n, on); if (!on) return; const u = t - a, hit = bump(t, a + .25, .2); n.firstElementChild.style.transform = `scale(${1.12 - u * .14}) rotate(${(i % 2 ? 1 : -1) * (1 - u * 2) * .8}deg) translate(${hit * 10 * Math.sin(u * 90)}px,${hit * 12}px)`; n.firstElementChild.style.filter = `brightness(${.92 - .4 * P(t, a + .25, .1)})`; s.forEach((q, j) => setStroke([...q.children], eo(P(t, a + .2 + j * .09, .09)))); });
  });
} else {
  const table = el('<div class="mem table"></div>', mem), POS = [[1350, 300, 6], [570, 310, -7], [1340, 790, -4], [580, 785, 5]];
  const cards = PROPS.map((p, i) => el(`<div class="card3">${p.replace("0 0 1920 1080", "240 0 1440 1080")}</div>`, table));
  const line = el(`<div class="mem"><svg viewBox="0 0 1920 1080">${brush('M1840 90C1500 250 1250 420 960 330C700 250 480 130 200 470C140 640 330 560 620 610C960 660 1090 560 1330 700C1540 820 1640 900 1500 960C1200 1060 780 900 130 980')}</svg></div>`, table), lp = [...line.querySelectorAll('.stk')];
  const KEY = [[7.2, 0], [7.3, .24], [7.7, .24], [7.8, .47], [8.2, .47], [8.3, .74], [8.7, .74], [8.85, 1]]; // one stroke, one memory per beat
  tick(t => {
    table.style.display = t >= 7 && t < 9 ? 'block' : 'none'; if (t < 7 || t >= 9) return;
    const z = 1.0 + .05 * P(t, 7, 2); table.style.transform = `scale(${z})`;
    cards.forEach((c, i) => { const a = 7 + i * .5, k = i === 0 ? 1 - Math.pow(1 - P(t, a - .1, .2), 2) : P(t, a - .16, .16), e = ei(k), hit = bump(t, a, .2); show(c, t >= a - .16); const [x, y, r] = POS[i]; c.style.transform = `translate(${x}px,${y - (1 - e) * 260}px) translate(-50%,-50%) scale(${lerp(1.7, .56, e) + hit * .012}) rotate(${r + (1 - e) * 24}deg)`; c.style.opacity = clamp(k * 3); c.style.filter = `brightness(${.95 - .4 * P(t, a + .28, .12)})`; });
    let k = 0; for (let i = 0; i < KEY.length - 1; i++) if (t >= KEY[i][0]) k = lerp(KEY[i][1], KEY[i + 1][1], P(t, KEY[i][0], KEY[i + 1][0] - KEY[i][0]));
    setStroke(lp, k);
  });
}

// ---------- 9–12: silence, the dot, THE DROP ----------
const R1 = rng(5), burst = Array.from({ length: 170 }, () => ({ a: R1() * 6.283, v: 300 + R1() * 1500, r: 2 + R1() * 7, l: .6 + R1() * 1.2, w: R1() < .25 }));
tick(t => {
  const on = t >= 9 && t < 12.6; show(fx, on); if (!on) return;
  gx.clearRect(0, 0, W, H);
  if (t < 10) { gx.fillStyle = '#000'; gx.fillRect(0, 0, W, H); const p = Math.max(bump(t, 9, .45), bump(t, 9.5, .45)), r = 15 + 11 * p + 5 * P(t, 9.85, .15); const q = gx.createRadialGradient(960, 540, 0, 960, 540, r * 5); q.addColorStop(0, `rgba(34,197,94,${.35 + .3 * p})`); q.addColorStop(1, 'rgba(34,197,94,0)'); gx.fillStyle = q; gx.fillRect(700, 280, 520, 520); gx.fillStyle = '#22C55E'; gx.beginPath(); gx.arc(960, 540, r, 0, 7); gx.fill(); return; }
  const u = t - 10; gx.globalCompositeOperation = 'lighter';
  const f = bump(t, 10, .5); if (f) { const q = gx.createRadialGradient(960, 470, 0, 960, 470, 390); q.addColorStop(0, `rgba(220,252,231,${f})`); q.addColorStop(.35, `rgba(34,197,94,${.6 * f})`); q.addColorStop(1, 'rgba(34,197,94,0)'); gx.fillStyle = q; gx.fillRect(570, 80, 780, 780); }
  for (const [d, w] of [[0, 14], [.12, 5]]) { const k = eo(P(u, d, .9)); if (k > 0 && k < 1) { gx.strokeStyle = `rgba(74,222,128,${.8 * (1 - k)})`; gx.lineWidth = w * (1 - k) + 1; gx.beginPath(); gx.arc(960, 470, 60 + 1150 * k, 0, 7); gx.stroke(); } }
  for (const p of burst) { if (u > p.l) continue; const k = 1 - Math.exp(-u * 2.6), x = 960 + Math.cos(p.a) * p.v * k, y = 470 + Math.sin(p.a) * p.v * k * .8 + 180 * u * u, al = 1 - u / p.l; gx.strokeStyle = p.w ? `rgba(240,255,246,${al})` : `rgba(34,197,94,${al})`; gx.lineWidth = p.r * al; gx.lineCap = 'round'; const s = 30 * Math.exp(-u * 3); gx.beginPath(); gx.moveTo(x, y); gx.lineTo(x - Math.cos(p.a) * s, y - Math.sin(p.a) * s); gx.stroke(); }
  gx.globalCompositeOperation = 'source-over';
});
const logo = $('#logo'), parts = $$('#logo .lp'), lw = $$('#lword > span');
tick(t => {
  show($('#bg'), t >= 10); show(logo, t >= 10 && t < 12.2); show($('#lword'), t >= 10 && t < 12.2); if (t < 10) return;
  $('.b1').style.transform = `translate(${-90 * (t - 10)}px,${40 * (t - 10)}px)`; $('.b2').style.transform = `translate(${70 * (t - 10)}px,${-30 * (t - 10)}px)`; $('#bg').style.opacity = eo(P(t, 10, .5));
  if (t >= 12.2) return;
  const out = ei(P(t, 11.72, .3));
  parts.forEach((p, i) => { const k = back(P(t, 10 + i * .07, .38)); p.style.transform = `translateY(${(1 - k) * 30}px) scale(${Math.max(0, k)})`; });
  logo.style.transform = `translate(-50%,-50%) scale(${(1 + .04 * P(t, 10, 2)) * (1 + out * 2.6)})`; logo.style.opacity = 1 - out;
  lw.forEach((w, i) => { const k = eo5(P(t, 10.25 + i * .16, .5)); w.style.opacity = k * (1 - out); w.style.transform = `translateY(${(1 - k) * 90}px) scale(${1 + out})`; });
});

// ---------- 12–16: six real screens, one per beat, then one phone ----------
const FLY = [['next', 'تمرينك'], ['record', 'رقم جديد'], ['cardio', 'كارديو'], ['body', 'جسمك'], ['coach', 'الكوتش'], ['desk', 'الجيم']];
const RIG = { x: 539, y: 540, s: 1.13 };
const fly = $('#fly');
FLY.forEach(([k, w], i) => {
  const side = i % 2 ? 1 : -1, wide = k === 'desk';
  const n = el(`<div class="flyer">${SCREENS[k]()}</div>`, fly), a = 12 + i * .5;
  const c = n.firstElementChild; c.style.cssText += wide ? 'position:absolute;left:-640px;top:-380px' : 'position:absolute;left:-209px;top:-436px';
  const wd = el(`<div class="fw">${w}</div>`, $('#flyw'));
  const clock = n.querySelector('.clock');
  tick(t => {
    const u = t - a, on = u > -.32 && u < .86 && t < 15; const home = t >= 14.94;
    if (clock) clock.textContent = `29:${String(clamp(34 + Math.floor((t - 12.7) * 6), 34, 40)).padStart(2, '0')}`;
    let x, y, z, ry, rz = 0, op = 1;
    if (!home) {
      show(n, on); if (!on) { show(wd, false); return; }
      const inn = eo(P(u, -.22, .25)), dr = clamp(u, 0, .42), ex = wide ? 0 : ei(P(u, .28, .22));
      x = side * (lerp(2300, wide ? 345 : 330, inn) - dr * 90 + ex * 260); y = lerp(-220, 0, inn) + ex * (i % 2 ? -1 : 1) * 1300; z = lerp(-2600, wide ? -250 : 130, inn) + dr * 260 + ex * 700;
      ry = -side * (lerp(62, wide ? 13 : 20, inn) - dr * 16 + ex * 40); rz = side * (1 - inn) * 14; op = clamp(inn * 2.5) * (1 - P(u, .5, .08));
      n.style.transform = `translate3d(${960 + x}px,${540 + y}px,${z}px) rotateY(${ry}deg) rotateZ(${rz}deg) scale(1.02)`; n.style.zIndex = 10 + i; n.style.opacity = op;
    } else { // 15.0–15.5: all six snap into the phone of chapter 1
      show(n, t < 15.52 || i === 0);
      const s0 = wide ? 14.93 : 14.9 + i * .012, q = eio(P(t, s0, 15.5 - s0)), ang = -1.9 + i * 1.2;
      x = lerp(wide ? 1230 : 960 + Math.cos(ang) * 1050, RIG.x, q); y = lerp(wide ? 540 : 540 + Math.sin(ang) * 640, RIG.y, q); z = lerp(wide ? -130 : 350, 0, q); const sc = lerp(wide ? 1.02 : .95, i ? (wide ? .3 : 1.02) : RIG.s, q);
      const st = i === 0 ? .05 * bump(t, 15.5, .25) : 0;
      n.style.transform = `translate3d(${x}px,${y}px,${z * (1 - q)}px) rotateY(${lerp(wide ? -7 : (i - 2.5) * 25, 0, q)}deg) rotateZ(${lerp(wide ? 0 : (i - 2.5) * 16, 0, q)}deg) scale(${sc * (1 + st)})`; n.style.zIndex = i === 0 ? 40 : 30 - i; n.style.opacity = wide ? 1 - P(t, 15.38, .1) : P(t, s0 - .01, .07);
      show(wd, false); return;
    }
    const wo = u >= -.034 && u < .4; show(wd, wo); const wk = eo(P(u, -.034, .14)); wd.style.cssText += `;${side < 0 ? 'right:150px;left:auto' : 'left:150px;right:auto'};transform:translateX(${side * -1 * (1 - wk) * -120 - side * u * 40}px);opacity:${clamp(wk * 2)}`;
  });
});
tick(t => { const r = $('#snap'), k = eo(P(t, 15.5, .5)); show(r, t >= 15.5 && k < 1); r.style.transform = `translate(-50%,-50%) scale(${.7 + k * .9})`; r.style.opacity = (1 - k) * .7; });
