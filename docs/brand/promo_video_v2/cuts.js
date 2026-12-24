// The five films: [from, to, title, small line, place] and [from, to, picture, first second of the picture, speed].
const S = 'beside', TP = 'top', TW = 'top wide', C = 'chap';
const cap = (a, b, t, s, m, e) => [a, b, t, s || '', m, e];
// how to reach the owner: build/contact.js (made by build.sh from CONTACT_WHATSAPP and CONTACT_EMAIL, never in git)
const REACH = window.CONTACT ? `<div class="reach">${CONTACT.qr}<div><b>واتساب</b><i>${CONTACT.whatsapp}</i><i class="ml">${CONTACT.email}</i><i class="st">azmm.pages.dev</i></div></div>` : '';
const T1 = 'المتدرب', T2 = 'الكوتش أونلاين', T3 = 'الجيم والكابتن', T4 = 'Azm Desk';
// from, to, picture, place, title, small line
const MASTER = [
  [16, 22, 'next', S, 'تمرينك الجاي.. جاهز', 'آخر مرة، ووزن النهارده'], [22, 28, 'trend', S, 'تزوّد ولا تثبّت؟ مكتوبة قدامك'], [28, 34, 'log', S, 'دوسة واحدة.. واتسجّلت', 'كل مجموعة بتتحفظ لحظة ما تسجّلها'],
  [34, 38, 'rest', S, 'الراحة خلصت؟ موبايلك بيرنّ', 'حتى وهو مقفول، والإشعارات شغالة'], [38, 42, 'superset', S, 'سوبر سيت؟ ماشي معاك'], [42, 46, 'cardioPlan', S, 'جديد: الكارديو في خطتك'], [46, 52, 'cardio', S, 'شغّل الساعة.. أو اكتب الرقم'],
  [52, 56, 'history', S, `أسرع بـ ${'\u2066'}1:20${'\u2069'}`, 'والسرعة محسوبة لكل كيلو'], [56, 62, 'record', S, 'عاش! شوف عملت إيه'], [62, 66, 'levels', S, 'ومستواك بيكبر معاك'], [66, 70, 'library', S, 'مش عارف التمرين؟ شوفه'], [70, 74, 'video', S, 'الفيديو معاك وانت بتتمرن'],
  [74, 76, 'note', S, 'اكتب ملاحظة.. تلاقيها المرة الجاية'], [76, 80, 'body', S, 'وزنك وقياساتك في مكان واحد'], [80, 84, 'compare', S, 'صورك جنب بعض.. شوف الفرق', 'صور التقدّم بتفضل على موبايلك'], [84, 88, 'share', S, 'محدش يشوفها.. إلا بموافقتك'],
  [88, 94, 'move', S, 'العب.. والكاميرا تعدّ'], [94, 98, 'moveEnd', S, 'مفيش تسجيل ولا صور', 'العدّ على موبايلك'], [98, 102, 'help', S, 'عايز تعمل إيه؟ اكتبها'], [102, 106, 'ai', S, 'أو اسأل المرشد الذكي', 'اختياري · مش متاح في كل الدول'], [106, 108, 'restore', S, 'غيّرت موبايلك؟ تمارينك معاك', 'لو مفعّل النسخة الاحتياطية'],
  [108, 112, 'coachOpen', C, 'بتدرّب أونلاين؟ دي مساحتك', '', T2], [112, 116, 'invite', TP, 'ابعت لينكك.. واقبل عملاءك'], [116, 122, 'coachPlan', TP, 'اكتبها على الويب.. تظهر في تمرينه'], [122, 126, 'checkin', S, 'كل أسبوع.. متابعة بالصور'], [126, 130, 'planned', TW, 'المخطط قدام اللي اتعمل'],
  [130, 134, 'reply', TP, 'ردّك يوصله على موبايله'], [134, 138, 'chat', TP, 'رسايلكم في مكان واحد'], [138, 140, 'week', TW, 'مين محتاجك الأسبوع ده؟'], [140, 144, 'fees', TP, 'مين دفع.. ولحد إمتى', 'تسجيل بس، الدفع برّه عزم · عايز مساحتك؟ كلّمنا'],
  [144, 148, 'gymOpen', C, 'ودلوقتي.. دورك يا كابتن', '', T3], [148, 154, 'excel', TW, 'أسامي الجيم كلها.. من Excel'], [154, 160, 'cards', TP, 'كارت لكل متدرب.. يمسح ويدخل'], [160, 164, 'template', TP, 'عدّل مرة.. وطبّق على الكل'], [164, 170, 'exercises', TP, 'تمارين جيمك.. بصورك وخطواتك'],
  [170, 176, 'progress', TW, 'شوف كل متدرب وصل لفين'], [176, 180, 'staff', TW, 'وكل كابتن بصلاحياته'], [180, 184, 'colour', TP, 'التطبيق بلون جيمك.. وعليه لوجوك'], [184, 188, 'news', TP, 'خبر الجيم.. يوصل إشعار', 'للي مفعّل الإشعارات'],
  [188, 192, 'deskOpen', C, 'والريسبشن؟ له برنامجه', 'لويندوز', T4], [192, 198, 'scan', TW, 'امسح الكارنيه.. وادخل'], [198, 204, 'card', S, 'كارت الجيم على الموبايل'], [204, 208, 'sell', TW, 'اشتراك.. بيع.. مصروف'], [208, 212, 'cash', TW, 'الدرج بيقفل مظبوط'],
  [212, 216, 'debts', TW, 'والديون والنسخ محسوبين', 'شغال من غير نت، والنسخة بتترفع لما يرجع'], [216, 220, 'follow', TW, 'هيخلص قريب؟ كلّمه بدوسة', 'الرسالة جاهزة، وانت اللي بتبعتها'], [220, 222, 'gone', TW, 'واللي بطّلوا ييجوا؟ قدامك'], [222, 226, 'request', TP, 'يطلب التجديد من موبايله', 'في الجيمات اللي مفعّلة الطلبات'],
  [226, 228, 'alerts', TW, 'أي حاجة غريبة.. توصلك', 'لصاحب الجيم'], [228, 232, 'ownerWeek', TW, 'وأسبوعك كله في كارت', 'عايز Azm Desk؟ كلّمنا'],
];
const FILMS = {
  master: { caps: MASTER.map(([a, b, , m, t, s, e]) => (m === C ? cap(a, a + 2, t, s, C, e) : cap(a, b, t, s, m))).concat([cap(232, 236, 'كل ده.. عزم', '', C)]), vis: MASTER.map(([a, b, p, m]) => [a, b, p, 0, 1, m === C]), wall: [232, 236], end: [236, 240, 'جيمك.. في جيب كل متدرب', 'للكوتش وصاحب الجيم: كلّمنا'] },
  trainee: { hook: 'trainee', q: 'كنت بشيل كام؟', caps: [cap(4, 10, 'تمرينك الجاي.. جاهز'), cap(10, 16, 'دوسة واحدة.. واتسجّلت'), cap(16, 22, 'جديد: الكارديو'), cap(22, 28, 'رقم جديد.. ومستوى جديد'), cap(28, 34, 'جسمك وتقدّمك في مكان واحد')], vis: [[4, 7, 'next', 0], [7, 10, 'trend', .3], [10, 13, 'log', .3], [13, 16, 'rest', .8], [16, 19, 'cardio', 0], [19, 22, 'history', .3], [22, 25, 'record', 0, 1.2], [25, 28, 'levels', 0, 1.2], [28, 31, 'body', 0], [31, 34, 'move', .9]], end: [34, 40, 'عزم فاكر عنك.', ''] },
  coach: { hook: 'coach', q: 'مين فيهم محتاجك دلوقتي؟', caps: [cap(4, 10, 'ابعت لينكك.. واقبل عملاءك'), cap(10, 16, 'ملاحظتك جوه تمرينه'), cap(16, 22, 'متابعة كل أسبوع.. بالصور'), cap(22, 28, 'شوف مين محتاجك الأسبوع ده'), cap(28, 32, 'مين دفع.. ولحد إمتى', 'تسجيل بس، الدفع برّه عزم')], vis: [[4, 10, 'invite', 0, .75], [10, 16, 'coachPlan', 0], [16, 19, 'checkin', .3, 1.1], [19, 22, 'reply', .5, 1.1], [22, 25, 'week', 0], [25, 28, 'chat', .6, 1.1], [28, 32, 'fees', 0]], end: [32, 38, 'عايز مساحتك؟ كلّمنا', ''] },
  gym: { hook: 'gym', q: 'عدّل خطة واحدة.. توصل للكل', caps: [cap(4, 10, 'أسامي الجيم كلها.. من Excel'), cap(10, 16, 'عدّل مرة.. وطبّق على الكل'), cap(16, 22, 'شوف كل متدرب وصل لفين'), cap(22, 28, 'التطبيق بلون جيمك'), cap(28, 32, 'خبر الجيم.. يوصل إشعار', 'للي مفعّل الإشعارات')], vis: [[4, 7, 'excel', .2, 1.7], [7, 10, 'cards', 1.2, 1.5], [10, 16, 'template', 0, .7], [16, 20, 'progress', .6, 1.4], [20, 22, 'staff', .3, 1.6], [22, 28, 'colour', 0, .68], [28, 32, 'news', 0]], end: [32, 38, 'جيمك.. في جيب كل متدرب', 'لصاحب الجيم والكابتن: كلّمنا'] },
  desk: { hook: 'desk', q: 'اشتراكه خلص ولا لسه؟', caps: [cap(4, 10, 'امسح الكارنيه.. وادخل'), cap(10, 16, 'اشتراك.. بيع.. مصروف'), cap(16, 22, 'هيخلص قريب؟ كلّمه بدوسة', 'الرسالة جاهزة، وانت اللي بتبعتها'), cap(22, 28, 'يطلب التجديد من موبايله', 'في الجيمات اللي مفعّلة الطلبات'), cap(28, 32, 'وأسبوعك كله في كارت')], vis: [[4, 10, 'scan', 0], [10, 14, 'sell', 0], [14, 16, 'cash', 1.4], [16, 22, 'follow', 0, .7], [22, 28, 'request', 0, .7], [28, 30, 'alerts', 0], [30, 32, 'ownerWeek', 0]], end: [32, 38, 'عايز Azm\u00a0Desk؟ كلّمنا', 'لويندوز'] },
};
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

// ---------- 232-236: everything together ----------
if (FM.wall) { const R = rng(9), N0 = ['c_plan1', 'g_prog1', 'd_ok', 'g_codes', 'c_checkin', 'd_cash1', 'g_tpl1', 'c_msg1', 'd_till', 'g_col_purple', 'o_week', 'd_req'], root = el('<div class="lay" style="perspective:1600px"></div>', film); film.insertBefore(root, capL);
  const L = N0.map((s, i) => ({ n: el(`<div class="tile" style="width:560px"><img src="img/web/${s}.jpg"></div>`, root), x: 250 + (i % 4) * 475, y: 170 + Math.floor(i / 4) * 370, r: (R() - .5) * 16, d: i * .11 }));
  tick(t => { const on = t >= 232 && t < 236; root.style.display = on ? 'block' : 'none'; if (!on) return; const u = t - 232, c = eio(P(u, 2.9, .95)); L.forEach(q => { const k = eo5(P(u, q.d, .6)); q.n.style.opacity = clamp(k * 2) * (.62 - .2 * P(u, 1.4, .4)) * (1 - P(u, 3.6, .25)); q.n.style.transform = `translate(${lerp(q.x, 960, c) - 280}px,${lerp(q.y, 470, c) - 170 + (1 - k) * 700}px) rotate(${q.r * (1 - c) + c * 40}deg) scale(${lerp(1, .06, c)})`; }); }); }

// ---------- the logo: 1 s after a hook, and the last card with the licence ----------
const LOGO = $('#logo').innerHTML; if (VT) $('#logo').remove(); // its gradients would be hidden with it
function logoCard(a, b, title, sub, last) {
  const own = `e${a}_`, reach = last && REACH && FILM !== 'trainee', art = LOGO.replace(/id="([^"]+)"/g, `id="${own}$1"`).replace(/url\(#/g, `url(#${own}`).replace(/href="#/g, `href="#${own}`); // its own gradients: the other logo may be hidden
  const n = el(`<div class="lay endc ${reach ? 'rch' : ''}"><div class="lg">${art}</div><div class="cp ${VT ? 'vert' : ''} et"><div class="tt">${title}</div>${reach ? `${sub ? `<div class="sb">${sub}</div>` : ''}${REACH}` : `${last ? '<div class="site">azmm.pages.dev</div>' : ''}${sub ? `<div class="sb">${sub}</div>` : ''}`}</div>${last ? '<div class="lic lat">Exercise drawings: Everkinetic · CC BY-SA 4.0</div>' : ''}</div>`, film), ps = $$('.lp', n);
  tick(t => { const on = t >= a && t < b; n.style.display = on ? 'block' : 'none'; if (!on) return; const u = t - a; ps.forEach((p, i) => { const k = back(P(u, i * .06, .34)); p.style.transform = `translateY(${(1 - k) * 30}px) scale(${Math.max(0, k)})`; }); $('.et', n).style.display = 'flex'; $('.tt', n).style.opacity = last ? P(u, .35, .35) : P(u, .1, .15); $$('.site,.sb,.reach,.lic', n).forEach((x, i) => { x.style.opacity = P(u, (reach ? .5 : .8) + i * (reach ? .12 : .25), .35); }); });
}
if (VT) logoCard(3, 4, 'عزم', '', false);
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
    return u => { const c = eio(P(u, 2.2, .7)); L.forEach((q, i) => { const k = ei(P(u, q.t, .55)); const keep = i === 39; q.n.style.opacity = k > 0 ? (keep ? 1 : 1 - .75 * c) : 0; q.n.style.transform = `translate(${lerp(q.x + Math.sin(q.w + u * 3) * 40 * (1 - k), keep ? 370 : q.x, c)}px,${lerp(lerp(-460, q.y, k), keep ? 860 : q.y, c)}px) rotate(${lerp(q.r + (1 - k) * 60, keep ? 0 : q.r, c)}deg) scale(${keep ? 1 + .5 * c : 1})`; q.n.style.zIndex = i; if (keep) q.n.style.boxShadow = `0 0 0 ${8 * c}px #22C55E,0 20px 60px #000a`; }); }; },
  desk() { const root = el('<div class="lay"></div>', film); film.insertBefore(root, capL); const Q0 = Array.from({ length: 7 }, (_, i) => el(`<svg class="abs hq" viewBox="0 0 100 260" width="210" height="546"><circle cx="50" cy="32" r="26"/><path d="M14 92q36-34 72 0l6 84H8zM22 176h24v84H22zM54 176h24v84H54z"/></svg>`, root)), led = el(`<div class="hb"><div class="pg2">${[['كريم عادل', '3 شهور', '؟'], ['منى فؤاد', 'شهر', 'خلص؟'], ['ياسين علاء', 'شهر', '؟؟'], ['هنا سامح', '3 شهور', 'دفعت'], ['عمر نبيل', 'شهر', '؟'], ['ليلى حسن', '؟', '؟']].map(r => `<p>${r.map(x => `<span>${x}</span>`).join('')}</p>`).join('')}</div><i></i></div>`, root);
    return u => { Q0.forEach((n, i) => { const x = 930 - i * 165 + 40 * (1 - eo(P(u, 0, 1.2))) - 60, b = Math.abs(Math.sin(u * 5 + i * 1.3)) * 10; n.style.transform = `translate(${x}px,${560 - b}px) scale(${1 - i * .015})`; n.style.opacity = 1 - i * .09; n.style.color = i === 0 ? '#4ADE80' : '#3b4a42'; }); led.style.transform = `translateY(${(1 - eo5(P(u, 0, .5))) * 200}px) rotate(-3deg)`; const k = (u * 1.1) % 1; $('i', led).style.top = `${70 + 78 * Math.floor(clamp(u * 2.2, 0, 5.9))}px`; }; },
};
const NAMES40 = ['كريم', 'منى', 'ياسين', 'هنا', 'عمر', 'ليلى', 'مازن', 'سلمى', 'يوسف', 'نور'];
if (FM.hook) { const kids = film.children.length, f = HOOK[FM.hook](), mine = [...film.children].filter(n => n !== layer && n !== capL && !n.classList.contains('bg') && !n.classList.contains('endc')); tick(t => { const on = t < 3; mine.forEach(n => { n.style.display = on ? '' : 'none'; }); if (on) f(t); }); }

// ---------- the intro runs only while it is on screen ----------
const REST = TK.slice(INTRO.length); TK.length = 0;
tick(t => { const intro = !VT && t < 16; if (!VT && t < 16.01) INTRO.forEach(f => f(t)); film.style.display = intro ? 'none' : 'block'; if (!intro) { REST.forEach(f => f(t)); $('.b1', film).style.transform = `translate(${Math.sin(t * .25) * 160}px,${Math.cos(t * .2) * 60}px)`; $('.b2', film).style.transform = `translate(${Math.cos(t * .22) * 160}px,0)`; } });
if (VT) { document.body.classList.add('v'); for (const n of $('#stage').children) if (n !== film) n.style.display = 'none'; }
window.__cues = () => { CUES.clear(); for (let t = 0; t < FM.end[1]; t += .1) __seek(t); return { end: FM.end[0], len: FM.end[1], cuts: FM.vis.map(v => v[0]).filter(t => t > 4 && t !== 16), events: [...CUES].map(x => x.split(' ')).map(([k, t]) => [k, +t]).filter((x, i, l) => !l.slice(0, i).some(y => y[0] === x[0] && Math.abs(y[1] - x[1]) < .06)) }; };

// ---------- covers: ?cover=1 draws one still, the same scenes laid out for a thumbnail ----------
const COVER = { master: [[['g_members', 20], ['d_ok', 230]], 'next', 1.6, 'جيمك.. في جيب كل متدرب'], trainee: [0, 'next', 1.8, 'كنت بشيل كام؟', 'عزم فاكر عنك'], coach: [[['c_week', 0]], 'chat', 4, 'مين محتاجك دلوقتي؟', 'مساحة الكوتش أونلاين'], gym: [[['g_members', 0]], 'planNew', 3.6, 'عدّل خطة واحدة.. توصل للكل', 'لوحة عزم للجيم والكابتن'], desk: [[['d_no', 0]], 'card', 1, 'اشتراكه خلص ولا لسه؟', 'Azm Desk للريسبشن'] };
if (Q.get('cover')) {
  const [shots, key, u, title, sub] = COVER[FILM]; TK.length = 0; for (const n of $('#stage').children) if (n !== film) n.style.display = 'none'; film.style.display = 'block'; for (const n of [...film.children]) if (!n.classList.contains('bg')) n.remove();
  const root = el('<div class="lay cov"></div>', film);
  (shots || []).forEach(([s, dy], i) => winVis(root, VT ? [40, 860, 1000, 560] : [560 + i * 330, 470 + dy, 1000, 560], [{ s, at: 0, to: VT ? (FILM === 'desk' ? [620, 220, 660, 320] : [440, 90, 560, 560]) : undefined }], { bar: s[0] === 'd' ? 'Azm Desk' : 'لوحة عزم' })(4, 9));
  const lay = el('<div class="lay"></div>', root); phoneVis(lay, key, VT ? [[0, 230, shots ? 1.25 : 1.5]] : [[0, 436, 1.12]], VT ? { x: shots ? 300 : 540, y: shots ? 1420 : 1160 } : { x: 330, y: 540 })(u, 9);
  el(`<div class="cvt"><div class="cl">${LOGO}</div><div class="tt">${title}</div>${sub ? `<div class="sb">${sub}</div>` : '<div class="sb">للمتدرب · للكوتش · للجيم · للريسبشن</div>'}</div>`, film);
}
