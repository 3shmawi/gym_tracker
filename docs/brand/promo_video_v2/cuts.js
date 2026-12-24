// The five films: [from, to, title, small line, place] and [from, to, picture, first second of the picture, speed].
const S = 'beside', TP = 'top', TW = 'top wide', C = 'chap';
const cap = (a, b, t, s, m, e) => [a, b, t, s || '', m, e];
// how to reach the owner: build/contact.js (made by build.sh from CONTACT_WHATSAPP and CONTACT_EMAIL, never in git)
const REACH = window.CONTACT ? `<div class="reach">${CONTACT.qr}<div><b>واتساب</b><i>${CONTACT.whatsapp}</i><i class="ml">${CONTACT.email}</i><i class="st">azmm.pages.dev</i></div></div>` : '';
const T1 = 'المتدرب', T2 = 'الكوتش أونلاين', T3 = 'الجيم والكابتن', T4 = 'Azm Desk';
// A scene: [seconds, title, small line, pictures [[name, seconds, first second, speed]], voice lines [[number in VOICE.txt, seconds after the cut]], place]
const CT = 'ctr', VO = .22;
const SC = {
  next: [4, 'تمرينك الجاي.. جاهز', 'آخر مرة، ووزن النهارده', [['next', 4]], [[1]], S],
  log: [3.5, 'دوسة واحدة.. واتسجّلت', '', [['log', 2.5, .4], ['superset', 1, 1]], [[2]], S],
  trend: [3, 'تزوّد ولا تثبّت؟ مكتوبة قدامك', '', [['trend', 3]], [[3]], S],
  rest: [2.5, 'الراحة خلصت؟ موبايلك بيرنّ', 'حتى وهو مقفول، والإشعارات شغالة', [['rest', 2.5, .8]], [[4]], S],
  cplan: [3, 'جديد: الكارديو في خطتك', '', [['cardioPlan', 3]], [[5]], S],
  cardio: [3, 'شغّل الساعة.. أو اكتب الرقم', '', [['cardio', 3, .3, 1.3]], [[6]], S],
  history: [3, `أسرع بـ ${'\u2066'}1:20${'\u2069'}`, 'والسرعة محسوبة لكل كيلو', [['history', 3, .2]], [[7]], S],
  record: [3.5, 'عاش! شوف عملت إيه', '', [['record', 2.25, .4, 1.4], ['levels', 1.25, .7]], [[8]], S],
  learn: [3, 'مش عارف التمرين؟ شوفه', 'المرشد الذكي اختياري · مش متاح في كل الدول', [['library', 1, .4], ['video', 1, .5], ['ai', 1, 2]], [[9]], S],
  bodyPix: [3.5, 'محدش يشوفها.. إلا بموافقتك', 'صور التقدّم بتفضل على موبايلك', [['body', 1, .8], ['compare', 1.25, .8], ['share', 1.25, .5]], [[10]], S],
  move: [3, 'العب.. والكاميرا تعدّ', 'مفيش تسجيل ولا صور', [['move', 3, .5]], [[11]], S],
  restore: [3, 'غيّرت موبايلك؟ تمارينك معاك', 'لو مفعّل النسخة الاحتياطية', [['restore', 3]], [[12]], S],
  link: [3, 'ابعت لينكك.. واقبل عملاءك', '', [['xLink', 3]], [[14]], CT],
  plan: [2.5, 'اكتبها على الويب', '', [['xCPlan', 2.5]], [[15]], CT],
  weight: [2.5, 'تظهر جوه تمرينه', '', [['pWeight', 2.5, .8]], [[16]], S],
  checkin: [3.5, 'كل أسبوع.. متابعة بالصور', 'الصور اختيار العميل', [['checkin', 3.5]], [[17]], S],
  reply: [3.5, 'شوف عمل إيه.. وردّ عليه', '', [['xReply', 3.5]], [[18]], CT],
  chat: [2.5, 'رسايلكم في مكان واحد', '', [['pChat', 2.5, .5, 1.2]], [[19]], S],
  week: [3, 'مين محتاجك الأسبوع ده؟', '', [['xWeek', 3]], [[20]], CT],
  fees: [4, 'مين دفع.. ولحد إمتى', 'تسجيل بس، الدفع برّه عزم · عايز مساحتك؟ كلّمنا', [['xFees', 4]], [[21], [22, 2.15]], CT],
  excel: [3, 'أسامي الجيم كلها.. من Excel', '', [['xExcel', 3]], [[24]], CT],
  cards: [2, 'كارت لكل متدرب', '', [['xCards', 2]], [[25]], CT],
  joined: [2, 'يمسحه ويدخل', '', [['pJoined', 2, .9, 1.2]], [], S],
  tpl: [3.5, 'عدّل مرة.. وطبّق على الكل', '', [['xTpl', 3.5]], [[26]], CT],
  planNew: [3, 'توصل لموبايل كل متدرب', '', [['pPlan', 3, 1.8]], [[27]], S],
  prog: [3, 'شوف كل متدرب وصل لفين', '', [['xProg', 3]], [[28]], CT],
  team: [3, 'تمارين جيمك.. وصلاحيات كباتنك', '', [['xTeam', 3]], [[29, .9]], CT],
  col: [2, 'التطبيق بلون جيمك', '', [['xCol', 2]], [[30]], CT],
  colPhone: [2, 'وعليه اللوجو بتاعك', '', [['pColour', 2, 2.76]], [], S],
  news: [3, 'خبر الجيم.. يوصل إشعار', 'للي مفعّل الإشعارات', [['pNews', 3, 1]], [[31]], S],
  scan: [5, 'امسح الكارنيه.. وادخل', '', [['xScan', 5]], [[33], [34, 2.4]], CT],
  sell: [3, 'اشتراك.. بيع.. مصروف', '', [['xSell', 3]], [[35]], CT],
  cash: [2.5, 'الدرج بيقفل مظبوط', '', [['xCash', 2.5]], [[36]], CT],
  safe: [2.5, 'شغال من غير نت', 'والنسخة بتترفع لما يرجع', [['xSafe', 2.5]], [[37]], CT],
  follow: [3, 'هيخلص قريب؟ كلّمه بدوسة', 'الرسالة جاهزة، وانت اللي بتبعتها', [['xFollow', 3]], [[38]], CT],
  card: [2, 'كارت الجيم على الموبايل', '', [['card', 2, .4]], [], S],
  renew: [2.5, 'يطلب التجديد من موبايله', 'في الجيمات اللي مفعّلة الطلبات', [['pRenew', 2.5, .2]], [[39]], S],
  req: [2, 'والطلب يوصل للريسبشن', '', [['xReq', 2]], [], CT],
  owner: [2.5, 'وأسبوعك كله في كارت', '', [['xOwner', 2.5]], [[40]], CT],
  alerts: [2, 'أي حاجة غريبة.. توصلك', 'لصاحب الجيم · عايز Azm Desk؟ كلّمنا', [['xAlerts', 2]], [[41, .1]], CT],
};
const CH = { coach: ['coachOpen', 'بتدرّب أونلاين؟ دي مساحتك', '', T2, 13], gym: ['gymOpen', 'ودلوقتي.. دورك يا كابتن', '', T3, 23], desk: ['deskOpen', 'والريسبشن؟ له برنامجه', 'لويندوز', T4, 32] };
const FILM_OF = (from, list, more) => {
  const f = { caps: [], vis: [], vo: [], chaps: [], ...more }; let t = from;
  list.forEach(k => {
    if (CH[k]) { const [p, title, sub, eb, v] = CH[k]; f.chaps.push(t); f.caps.push(cap(t, t + 2, title, sub, C, eb)); f.vis.push([t, t + 3.5, p, 0, 1, true]); f.vo.push([v, t + VO]); t += 3.5; return; }
    const [d, title, sub, pics, says, place] = SC[k]; f.caps.push(cap(t, t + d, title, sub, place)); let q = t; pics.forEach(([p, len, at = 0, sp = 1]) => { f.vis.push([q, q + len, p, at, sp]); q += len; }); says.forEach(([v, at = VO]) => f.vo.push([v, t + at])); t += d;
  });
  if (f.wall) { f.caps.push(cap(t, t + 2.5, 'كل ده.. عزم', '', C)); f.wall = [t, t + 2.5]; f.vo.push([42, t + .7]); t += 2.5; }
  const [len, title, sub, v] = f.last; f.vo.push([v, t + .35]); f.end = [t, t + len, title, sub]; return f;
};
const FILMS = {
  master: FILM_OF(16, ['next', 'log', 'trend', 'rest', 'cplan', 'cardio', 'history', 'record', 'learn', 'bodyPix', 'move', 'restore', 'coach', 'link', 'plan', 'weight', 'checkin', 'reply', 'chat', 'week', 'fees', 'gym', 'excel', 'cards', 'joined', 'tpl', 'planNew', 'prog', 'team', 'col', 'colPhone', 'news', 'desk', 'scan', 'sell', 'cash', 'safe', 'follow', 'card', 'renew', 'req', 'owner', 'alerts'], { wall: 1, last: [7, 'جيمك.. في جيب كل متدرب', 'للكوتش وصاحب الجيم: كلّمنا', 43] }),
  trainee: FILM_OF(4, ['next', 'trend', 'log', 'rest', 'cplan', 'cardio', 'history', 'record', 'move'], { hook: 'trainee', q: 'كنت بشيل كام؟', vo: [[44, .5]], last: [6.5, 'عزم فاكر عنك.', '', 48] }),
  coach: FILM_OF(4, ['link', 'plan', 'weight', 'checkin', 'reply', 'chat', 'week', 'fees'], { hook: 'coach', q: 'مين فيهم محتاجك دلوقتي؟', vo: [[45, .5]], last: [6.5, 'عايز مساحتك؟ كلّمنا', '', 22] }),
  gym: FILM_OF(4, ['excel', 'cards', 'joined', 'tpl', 'planNew', 'prog', 'team', 'col', 'colPhone', 'news'], { hook: 'gym', q: 'عدّل خطة واحدة.. توصل للكل', vo: [[46, .3]], last: [7.5, 'جيمك.. في جيب كل متدرب', 'لصاحب الجيم والكابتن: كلّمنا', 43] }),
  desk: FILM_OF(4, ['scan', 'sell', 'cash', 'safe', 'follow', 'renew', 'req', 'owner'], { hook: 'desk', q: 'اشتراكه خلص ولا لسه؟', vo: [[47, .5]], last: [8, 'عايز Azm\u00a0Desk؟ كلّمنا', 'لويندوز', 41] }),
};
FILMS.coach.vo = FILMS.coach.vo.filter(([v, t]) => v !== 22 || t >= FILMS.coach.end[0]); // said once there, on the last card
const FM = FILMS[FILM];

// ---------- background, pictures, captions ----------
el('<div class="bg"><div class="blob b1"></div><div class="blob b2"></div><div class="grid"></div></div>', film);
const layer = el('<div class="lay"></div>', film), capL = el('<div class="lay"></div>', film);
FM.vis.forEach(([a, b, key, from = 0, sp = 1, chap]) => {
  const root = el(`<div class="vis" ${!VT && a === 16 ? 'data-keep="1"' : ''}></div>`, layer), f = PIC[key](root), d0 = chap ? 2 : 0;
  tick(t => { const on = t >= a + d0 && t < b; root.style.display = on ? 'block' : 'none'; if (on) { Object.assign(CLK, { t, sp, a, b }); f((t - a - d0) * sp + from, b - a); } });
});
FM.caps.forEach(c => caption(c, capL));
if (FM.hook) caption([0, 3, FM.q, '', 'vert'], capL);

// ---------- everything together ----------
if (FM.wall) { const R = rng(9), N0 = ['c_plan1', 'g_prog1', 'd_ok', 'g_codes', 'c_checkin', 'd_cash1', 'g_tpl1', 'c_msg1', 'd_till', 'g_col_purple', 'o_week', 'd_req'], root = el('<div class="lay" style="perspective:1600px"></div>', film); film.insertBefore(root, capL);
  const L = N0.map((s, i) => ({ n: el(`<div class="tile" style="width:560px"><img src="img/web/${s}.jpg"></div>`, root), x: 250 + (i % 4) * 475, y: 170 + Math.floor(i / 4) * 370, r: (R() - .5) * 16, d: i * .11 }));
  tick(t => { const on = t >= FM.wall[0] && t < FM.wall[1]; root.style.display = on ? 'block' : 'none'; if (!on) return; const u = (t - FM.wall[0]) * 1.6, c = eio(P(u, 2.9, .95)); L.forEach(q => { const k = eo5(P(u, q.d, .6)); q.n.style.opacity = clamp(k * 2) * (.62 - .2 * P(u, 1.4, .4)) * (1 - P(u, 3.6, .25)); q.n.style.transform = `translate(${lerp(q.x, 960, c) - 280}px,${lerp(q.y, 470, c) - 170 + (1 - k) * 700}px) rotate(${q.r * (1 - c) + c * 40}deg) scale(${lerp(1, .06, c)})`; }); }); }

// ---------- the logo: 1 s after a hook, and the last card with the licence ----------
const LOGO = $('#logo').innerHTML; if (FILM !== 'master') $('#logo').remove(); // its gradients would be hidden with it
function logoCard(a, b, title, sub, last) {
  const own = `e${a}_`, reach = last && REACH && FILM !== 'trainee', art = LOGO.replace(/id="([^"]+)"/g, `id="${own}$1"`).replace(/url\(#/g, `url(#${own}`).replace(/href="#/g, `href="#${own}`); // its own gradients: the other logo may be hidden
  const n = el(`<div class="lay endc ${reach ? 'rch' : ''}"><div class="lg">${art}</div><div class="cp ${VT ? 'vert' : ''} et"><div class="tt">${title}</div>${reach ? `${sub ? `<div class="sb">${sub}</div>` : ''}${REACH}` : `${last ? '<div class="site">azmm.pages.dev</div>' : ''}${sub ? `<div class="sb">${sub}</div>` : ''}`}</div>${last ? '<div class="lic lat">Exercise drawings: Everkinetic · CC BY-SA 4.0</div>' : ''}</div>`, film), ps = $$('.lp', n);
  tick(t => { const on = t >= a && t < b; n.style.display = on ? 'block' : 'none'; if (!on) return; const u = t - a; ps.forEach((p, i) => { const k = back(P(u, i * .06, .34)); p.style.transform = `translateY(${(1 - k) * 30}px) scale(${Math.max(0, k)})`; }); $('.et', n).style.display = 'flex'; $('.tt', n).style.opacity = last ? P(u, .35, .35) : P(u, .1, .15); $$('.site,.sb,.reach,.lic', n).forEach((x, i) => { x.style.opacity = P(u, (reach ? .5 : .8) + i * (reach ? .12 : .25), .35); }); });
}
if (FM.hook) logoCard(3, 4, 'عزم', '', false);
logoCard(...FM.end, true);

// ---------- the four vertical hooks ----------
const HOOK = {
  trainee() { const c = el('<canvas width="1080" height="1920" class="abs" style="inset:0"></canvas>', film), g = c.getContext('2d'), n = el('<div class="hn n">60</div>', film); film.insertBefore(c, capL); film.insertBefore(n, capL); const V0 = ['60', '65', '57.5', '62.5', '55', '60', '65', '57.5'];
    return u => { g.fillStyle = '#000'; g.fillRect(0, 0, 1080, 1920); const q = g.createRadialGradient(540, 1250, 0, 540, 1250, 700); q.addColorStop(0, '#12402688'); q.addColorStop(1, '#0000'); g.fillStyle = q; g.fillRect(0, 500, 1080, 1420); const hit = [0, .5, 1], sh = hit.reduce((s, h) => s + (u > h && u < h + .3 ? Math.sin((u - h) * 70) * 10 * (1 - (u - h) / .3) : 0), 0), y = 1250 + sh; g.lineCap = 'round'; g.strokeStyle = '#8b9a91'; g.lineWidth = 22; g.beginPath(); g.moveTo(-20, y); g.lineTo(1100, y); g.stroke();
      [[0, 330], [.5, 275], [1, 215]].forEach(([h, r], i) => { for (const s of [-1, 1]) { const k = i ? eo(P(u, h - .3, .3)) : 1, x = 540 + s * (250 + i * 74) + s * (1 - k) * 700; g.save(); g.shadowColor = '#22C55E'; g.shadowBlur = 26 * bumpK(u, h, .5); const w = 62, gr = g.createLinearGradient(0, y - r, 0, y + r); gr.addColorStop(0, i % 2 ? '#3d4b43' : '#2BD368'); gr.addColorStop(.5, i % 2 ? '#1c2620' : '#148a3f'); gr.addColorStop(1, i % 2 ? '#0f1512' : '#0b4a24'); g.fillStyle = gr; g.beginPath(); g.roundRect(x - w / 2, y - r, w, 2 * r, 22); g.fill(); g.restore(); } });
      const f = Math.floor(u * 7); n.textContent = u < 1 ? ['20', '40'][Math.floor(u * 2)] : V0[f % 8]; n.style.transform = `translateX(-50%) scale(${1 + .1 * (1 - P((u * (u < 1 ? 2 : 7)) % 1, 0, .5))})`; }; },
  coach() { const root = el('<div class="lay"></div>', film); film.insertBefore(root, capL); const M = ['كابتن، الوزن ده صح؟', 'خلّصت التمرين', 'ينفع أبدّل يوم؟', 'فين خطة الأسبوع؟', 'صوّرتلك الأداء', 'كام سعر الشهر؟', 'مش قادر النهارده', 'بعتّ المتابعة', 'أزوّد ولا أثبّت؟', 'دفعت امبارح', 'ركبتي بتوجعني', 'أعمل كارديو إمتى؟', 'شوفت رسالتي؟', 'كابتن؟'], R = rng(4), P0 = ['كريم', 'منى', 'ياسين', 'هنا', 'عمر', 'ليلى', 'مازن'];
    const L = M.map((m, i) => ({ n: el(`<div class="hm"><i>${P0[i % 7][0]}</i><div><b>${P0[i % 7]}</b><span>${m}</span></div><u class="n">1</u></div>`, root), x: 60 + R() * 90, y: 600 + i * 68, r: (R() - .5) * 2.4, t: -.1 + i * .15 })); const cnt = el('<div class="hc">1</div>', root);
    return u => { L.forEach(q => { const k = back(P(u, q.t, .3)); q.n.style.opacity = P(u, q.t, .08); q.n.style.transform = `translate(${q.x}px,${q.y - (1 - k) * 260}px) rotate(${q.r}deg)`; }); const c = Math.min(14, 1 + Math.floor(Math.max(0, u + .1) / .15)); cnt.textContent = c; cnt.style.transform = `scale(${1 + .16 * (1 - P((u + .1) % .15, 0, .12)) * (c < 14 ? 1 : 0)})`; }; },
  gym() { const root = el('<div class="lay" style="z-index:0;-webkit-mask:linear-gradient(#0000 480px,#000 560px)"></div>', film); film.insertBefore(root, capL); const R = rng(11), L = Array.from({ length: 40 }, (_, i) => ({ n: el(`<div class="hp"><b>خطة ${NAMES40[i % 10]}</b>${'<s></s>'.repeat(6)}</div>`, root), x: 30 + R() * 720, y: 620 + R() * 780 + i * 4, r: (R() - .5) * 70, t: -.3 + i * .045, w: R() * 6 }));
    return u => { const c = eio(P(u, 2.2, .7)); L.forEach((q, i) => { const k = eo(P(u, q.t + .2, .45)), keep = i === 39; /* dropped from above the desk: a sheet never sweeps across the screen, so nothing flickers */ q.n.style.opacity = keep ? clamp(k * 2) : clamp(k * 2) * (1 - .75 * c); q.n.style.transform = `translate(${lerp(q.x, keep ? 370 : q.x, c)}px,${lerp(q.y - (1 - k) * 90, keep ? 860 : q.y, c)}px) rotate(${lerp(q.r + (1 - k) * 24, keep ? 0 : q.r, c)}deg) scale(${(1.7 - .7 * k) * (keep ? 1 + .5 * c : 1)})`; q.n.style.zIndex = i; if (keep) q.n.style.boxShadow = `0 0 0 ${8 * c}px #22C55E,0 20px 60px #000a`; }); }; },
  desk() { const root = el('<div class="lay"></div>', film); film.insertBefore(root, capL); const Q0 = Array.from({ length: 7 }, (_, i) => el(`<svg class="abs hq" viewBox="0 0 100 260" width="210" height="546"><circle cx="50" cy="32" r="26"/><path d="M14 92q36-34 72 0l6 84H8zM22 176h24v84H22zM54 176h24v84H54z"/></svg>`, root)), led = el(`<div class="hb"><div class="pg2">${[['كريم عادل', '3 شهور', '؟'], ['منى فؤاد', 'شهر', 'خلص؟'], ['ياسين علاء', 'شهر', '؟؟'], ['هنا سامح', '3 شهور', 'دفعت'], ['عمر نبيل', 'شهر', '؟'], ['ليلى حسن', '؟', '؟']].map(r => `<p>${r.map(x => `<span>${x}</span>`).join('')}</p>`).join('')}</div><i></i></div>`, root);
    return u => { Q0.forEach((n, i) => { const x = 930 - i * 165 + 40 * (1 - eo(P(u, 0, 1.2))) - 60, b = Math.abs(Math.sin(u * 5 + i * 1.3)) * 10; n.style.transform = `translate(${x}px,${560 - b}px) scale(${1 - i * .015})`; n.style.opacity = 1 - i * .09; n.style.color = i === 0 ? '#4ADE80' : '#3b4a42'; }); led.style.transform = `translateY(${(1 - eo5(P(u, 0, .5))) * 200}px) rotate(-3deg)`; const k = (u * 1.1) % 1; $('i', led).style.top = `${70 + 78 * Math.floor(clamp(u * 2.2, 0, 5.9))}px`; }; },
};
const NAMES40 = ['كريم', 'منى', 'ياسين', 'هنا', 'عمر', 'ليلى', 'مازن', 'سلمى', 'يوسف', 'نور'];
if (FM.hook) { const kids = film.children.length, f = HOOK[FM.hook](), mine = [...film.children].filter(n => n !== layer && n !== capL && !n.classList.contains('bg') && !n.classList.contains('endc')); tick(t => { const on = t < 3; mine.forEach(n => { n.style.display = on ? '' : 'none'; }); if (on) f(t); }); }

// ---------- the intro runs only while it is on screen ----------
const REST = TK.slice(INTRO.length); TK.length = 0;
tick(t => { const intro = FILM === 'master' && t < 16; if (FILM === 'master' && t < 16.01) INTRO.forEach(f => f(t)); film.style.display = intro ? 'none' : 'block'; if (!intro) { REST.forEach(f => f(t)); $('.b1', film).style.transform = `translate(${Math.sin(t * .25) * 160}px,${Math.cos(t * .2) * 60}px)`; $('.b2', film).style.transform = `translate(${Math.cos(t * .22) * 160}px,0)`; } });
if (VT) document.body.classList.add('v'); if (FILM !== 'master') { for (const n of $('#stage').children) if (n !== film) n.style.display = 'none'; }
window.__cues = () => { CUES.clear(); for (let t = 0; t < FM.end[1]; t += .1) __seek(t); return { end: FM.end[0], len: FM.end[1], vo: FM.vo, chaps: FM.chaps, cuts: FM.vis.map(v => v[0]).filter(t => t > 4 && t !== 16), events: [...CUES].map(x => x.split(' ')).map(([k, t]) => [k, +t]).filter((x, i, l) => !l.slice(0, i).some(y => y[0] === x[0] && Math.abs(y[1] - x[1]) < .06)) }; };

// ---------- covers: ?cover=1 draws one still, the same scenes laid out for a thumbnail ----------
const COVER = { master: [[['g_members', 20], ['d_ok', 230]], 'next', 1.6, 'جيمك.. في جيب كل متدرب'], trainee: [0, 'next', 1.8, 'كنت بشيل كام؟', 'عزم فاكر عنك'], coach: [[['c_week', 0]], 'chat', 4, 'مين محتاجك دلوقتي؟', 'مساحة الكوتش أونلاين'], gym: [[['g_members', 0]], 'planNew', 3.6, 'عدّل خطة واحدة.. توصل للكل', 'لوحة عزم للجيم والكابتن'], desk: [[['d_no', 0]], 'card', 1, 'اشتراكه خلص ولا لسه؟', 'Azm Desk للريسبشن'] };
if (Q.get('cover')) {
  const [shots, key, u, title, sub] = COVER[FILM]; TK.length = 0; for (const n of $('#stage').children) if (n !== film) n.style.display = 'none'; film.style.display = 'block'; for (const n of [...film.children]) if (!n.classList.contains('bg')) n.remove();
  const root = el('<div class="lay cov"></div>', film);
  (shots || []).forEach(([s, dy], i) => winVis(root, VT ? [40, 860, 1000, 560] : [560 + i * 330, 470 + dy, 1000, 560], [{ s, at: 0, to: VT ? (FILM === 'desk' ? [620, 220, 660, 320] : [440, 90, 560, 560]) : undefined }], { bar: s[0] === 'd' ? 'Azm Desk' : 'لوحة عزم' })(4, 9));
  const lay = el('<div class="lay"></div>', root); phoneVis(lay, key, VT ? [[0, 230, shots ? 1.25 : 1.5]] : [[0, 436, 1.12]], VT ? { x: shots ? 300 : 540, y: shots ? 1420 : 1160 } : { x: 330, y: 540 })(u, 9);
  el(`<div class="cvt"><div class="cl">${LOGO}</div><div class="tt">${title}</div>${sub ? `<div class="sb">${sub}</div>` : '<div class="sb">للمتدرب · للكوتش · للجيم · للريسبشن</div>'}</div>`, film);
}
