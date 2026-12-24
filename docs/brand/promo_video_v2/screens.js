// App and desk screens, redrawn from the golden screenshots (test/**/goldens/) and
// dashboard/src/desk. Words are copied from app_ar.arb and i18n/ar.ts. Data is made up.
const I = {
  menu: '<path d="M4 7h16M4 12h16M4 17h16"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>', flag: '<path d="M6 21V4h12l-2 4 2 4H6"/>',
  play: '<path d="M7 4.5v15l12-7.5z" fill="currentColor" stroke="none"/>', check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  swap: '<path d="M7 7h12l-3-3M17 17H5l3 3"/>', plus: '<path d="M12 5v14M5 12h14"/>', img: '<rect x="4" y="4" width="16" height="16" rx="2"/><path d="M7 16l3-4 2.500 3 2-2 3 3z" fill="currentColor" stroke="none"/>',
  scale: '<rect x="4" y="4" width="16" height="16" rx="2.500"/><path d="M9 9.500a4 4 0 0 1 6 0M12 9.500l1-1.500"/>', chev: '<path d="M14 6l-6 6 6 6"/>',
  send: '<path d="M21 4L3 12l18 8-4-8z" fill="currentColor" stroke="none"/>', stop: '<path d="M8 6v12M16 6v12"/>',
  bell: '<path d="M6 16V11a6 6 0 0 1 12 0v5l1.500 2h-15zM10 20.500h4"/>', home: '<path d="M4 11l8-7 8 7v9h-5v-6H9v6H4z"/>', scan: '<path d="M4 8V4h4M16 4h4v4M20 16v4h-4M8 20H4v-4M4 12h16"/>',
  cart: '<path d="M3 4h3l2.500 11h9L20 7H7"/><circle cx="10" cy="19" r="1.300"/><circle cx="16" cy="19" r="1.300"/>', people: '<circle cx="9" cy="8" r="3.200"/><path d="M3 19c0-3.500 2.700-5.500 6-5.500s6 2 6 5.500M16 5.500a3 3 0 0 1 0 5.500M17.500 14c2.200.7 3.500 2.400 3.500 5"/>',
  cash: '<rect x="3" y="6" width="18" height="12" rx="2"/><circle cx="12" cy="12" r="2.600"/>', receipt: '<path d="M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6"/>', chart: '<path d="M4 20h16M7 16v-5M12 16V6M17 16v-8"/>', cloud: '<path d="M7 18a4 4 0 0 1 0-8 5.500 5.500 0 0 1 10.500 1.500A3.300 3.300 0 0 1 17 18z"/>',
};
const ic = (n, s = 22, w = 2) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round">${I[n]}</svg>`;
const N = s => `<span class="n">${s}</span>`;
const th = (img, n) => `<div class="a-th"><img src="img/${img}.png">${n ? `<i class="n">${n}</i>` : ''}</div>`;
const bdg = { up: '↑ زوّد', keep: '→ ثبّت', down: '↓ قلّل', new: 'أول مرة' };
const badge = (k, txt) => `<span class="badge b-${k}">${txt || bdg[k]}</span>`;
const phone = (inner, id = '') => `<div class="dev" ${id ? `id="${id}"` : ''}><div class="ph"><div class="island"></div><div class="sbar"><span>9:41</span><span class="ic"><svg width="18" height="12" viewBox="0 0 18 12" fill="currentColor"><rect y="8" width="3" height="4" rx="1"/><rect x="5" y="5" width="3" height="7" rx="1"/><rect x="10" y="2.500" width="3" height="9.500" rx="1"/><rect x="15" width="3" height="12" rx="1"/></svg><span class="bat"></span></span></div><div class="scr">${inner}</div><div class="homeind"></div></div></div>`;
const bar = (title, sub, end, start = '') => `<div class="a-bar">${start}<div class="a-bt"><b>${title}</b>${sub ? `<span>${sub}</span>` : ''}</div>${end || ''}</div>`;
const rb = n => `<div class="a-rb">${ic(n)}</div>`;

const SCREENS = {
  next() {
    const r = (img, n, ar, en, meta, w, b) => `<div class="a-ex">${th(img, n)}<div class="g"><b>${ar}</b><span class="lat">${en}</span><span>${meta}</span></div><div class="a-w">${w ? `<b>${w}</b>` : ''}${badge(b)}</div></div>`;
    return phone(`${bar('التمرين الجاي', 'مستواك · متوسط', rb('menu'), `<img class="a-lv" src="img/icon_foreground.png">`)}
      <div class="a-day"><span>اليوم ${N(1)} من ${N(5)}</span><span class="green">${ic('swap', 16)} غيّر اليوم</span></div>
      <div class="a-h">بنش وضهر</div><div class="a-m">${N(7)} تمارين · ${N(21)} مجموعة</div>
      <div class="a-seg"><i class="on"></i><i></i><i></i><i></i><i></i></div>
      <div class="a-c">${r('flat_db_press', 1, 'دفع دمبل مستوي', 'Flat Dumbbell Press', `آخر مرة: ${N('3× 20×12')}`, `${N('22.5')} كجم`, 'up')}
      ${r('lat_pulldown_machine', 2, 'سحب عالي واسع', 'Wide Lat Pulldown', `آخر مرة: ${N('50×12, 11, 10')}`, `${N('50')} كجم`, 'keep')}
      ${r('incline_machine_press', 3, 'دفع جهاز عالي', 'Incline Machine Press', N('3×12'), '', 'new')}
      ${r('close_grip_row', 4, 'سحب أرضي ضيق', 'Close-Grip Seated Row', `آخر مرة: ${N('50×8, 7, 7')}`, `${N('47.5')} كجم`, 'down')}
      ${r('pec_deck', 5, 'فراشة', 'Pec Deck', N('3×12'), '', 'new')}
      ${r('abs', 6, 'بطن', 'Abs', N('3×15'), '', 'new')}</div>
      <div class="a-cta">${ic('play', 20)} ابدأ التمرين</div>`);
  },
  record() {
    const ln = (n, v) => `<div class="a-rec">${badge('up', 'رقم جديد')}<span class="g">${n}</span><b class="n">${v}</b></div>`;
    const li = (img, n, v) => `<div class="a-li">${th(img)}<span class="g">${n}</span>${N(v)}</div>`;
    return phone(`${bar('بنش وضهر', '', rb('flag'), rb('x'))}<div class="a-seg"><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i></div>
      <div style="opacity:.45;margin-top:14px">${li('flat_db_press', 'دفع دمبل مستوي', '3× 22.5×12')}${li('lat_pulldown_machine', 'سحب عالي واسع', '3× 52.5×12')}${li('incline_machine_press', 'دفع جهاز عالي', '3× 20×12')}</div>
      <div class="a-sheet"><div class="a-h c">عاش! خلّصت بنش وضهر</div><div class="a-m c">اليوم ${N(1)} من ${N(5)} · ${N(52)} دقيقة</div>
      <div class="a-st"><div><b class="n">21/21</b><span>مجموعات</span></div><div><b class="n">6,480</b><span>الحجم (كجم)</span></div><div><b class="n" style="color:var(--up)">2</b><span>أرقام جديدة</span></div></div>
      ${ln('دفع دمبل مستوي', '22.5×12')}${ln('سحب عالي واسع', '52.5×12')}<div class="a-cta s">${ic('flag', 20)} خلّص التمرين</div></div>`);
  },
  cardio() {
    return phone(`${bar('كارديو', '', rb('flag'), rb('x'))}<div class="a-seg"><i class="on"></i><i></i><i></i></div>
      <div class="a-c" style="padding:16px"><div class="a-ex" style="border:0;padding:0 0 8px"><div class="a-th lg"><svg width="42" height="42" viewBox="0 0 24 24" fill="none" stroke="#7C8B83" stroke-width="2.200" stroke-linecap="round"><path d="M8.500 15.500l7-7M5 13l6 6M13 5l6 6M3.500 16.500l4 4M16.500 3.500l4 4"/></svg></div><div class="g"><span class="green" style="font-weight:800">التمرين ${N(2)} من ${N(3)}</span><b style="font-size:23px">جري في الشارع</b><span class="lat">Outdoor run</span></div></div>
      <div class="a-m">آخر مرة: ${N(5)} كم · ${N('31:00')}</div><div class="a-pill on">جولة ${N(1)}</div><div class="a-sec">${ic('play', 18)} طريقة الأداء</div></div>
      <div class="a-sheet"><div class="row" style="justify-content:space-between"><b style="font-size:18px">جولة ${N(1)} من ${N(1)}</b><span class="a-m" style="margin:0">${N(5)} كم في أقل من ${N(30)} دقيقة</span></div>
      <div class="a-two"><div><span>الوقت</span><b class="n clock">29:40</b></div><div><span>المسافة</span><b>${N(5)} <small>كم</small></b></div></div>
      <div class="a-sec">${ic('stop', 18, 3)} وقّف</div><div class="a-cta s">${ic('check', 20, 3)} <span>سجّل ${N('29:40')} · ${N(5)} كم</span></div></div>`);
  },
  body() {
    const li = (a, b) => `<div class="a-li"><div class="a-th">${ic('scale', 20)}</div><div class="g"><b>${a}</b><span>${b}</span></div>${ic('chev', 18)}</div>`;
    return phone(`${bar('الجسم', '', rb('img'))}<div class="a-tabs"><i class="on">الوزن</i><i>نسبة الدهون</i><i>الوسط</i><i>ماء الجسم</i></div>
      <div class="a-c" style="padding:16px"><div class="a-m" style="margin:0">الوزن</div><div class="row" style="justify-content:space-between"><b style="font-size:42px;line-height:1.200">${N('81.0')} <small style="font-size:16px">كجم</small></b><span class="a-m">${N('−3.2')} كجم</span></div><div class="a-m" style="margin:0">${N(3)} شهور · من ${N('84.2')} كجم</div>
      <svg viewBox="0 0 326 150" style="width:100%;margin-top:10px"><path d="M0 12H326M0 74H326M0 138H326" stroke="#ffffff14"/><path class="a-line" pathLength="1" d="M8 14C40 20 60 52 96 60S150 66 186 92S250 112 318 134" fill="none" stroke="#22C55E" stroke-width="3.500" stroke-linecap="round"/><circle cx="318" cy="134" r="6" fill="#22C55E"/></svg>
      <div class="a-tabs s"><i>شهر</i><i class="on">${N(3)} شهور</i><i>سنة</i><i>الكل</i></div></div>
      <div class="a-m" style="margin:12px 6px 0">القياسات</div>${li(`${N('81.0')} كجم · دهون ${N('18.4%')}`, 'النهارده')}${li(`${N('82.0')} كجم · الوسط ${N('88')} سم`, `الخميس، ${N(10)} ديسمبر`)}<div class="a-cta">${ic('plus', 20, 3)} ضيف قياس</div>`);
  },
  coach() {
    const b = (t, h, me) => `<div class="a-b ${me ? 'me' : ''}">${t}</div><div class="a-bt2 ${me ? 'me' : ''}">${h}</div>`;
    return phone(`${bar('الكوتش سارة', '')}<div style="position:absolute;left:16px;right:16px;bottom:100px;display:flex;flex-direction:column">${b('عاش يا كريم، أسبوع قوي', `${N('10:30')} ص`)}${b('الظهر أحسن من الأسبوع اللي فات', `${N('11:12')} ص`, 1)}${b('تمام. زوّدنا السحب لـ ' + N('52.5') + ' كجم', `${N('11:20')} ص`)}${b('اتفقنا يا كوتش', `اتشافت · ${N('11:24')} ص`, 1)}${b('ركّز في آخر عدّتين النهارده', `${N('11:31')} ص`)}</div>
      <div class="a-comp"><div>اكتب رسالة</div><i>${ic('send', 22)}</i></div>`);
  },
  desk() {
    const rail = ['home', 'scan', 'cart', 'people', 'bell', 'swap', 'cash', 'receipt', 'chart', 'cloud'].map((n, i) => `<i class="${i === 1 ? 'on' : ''}">${ic(n, 22)}</i>`).join('');
    const row = (n, s, h, c) => `<div class="d-row"><i class="d-ini">${n[0]}</i><div class="g"><b>${n}</b><span style="color:${c}">${s}</span></div>${N(h)}</div>`;
    return `<div class="desk"><div class="d-win"><span class="lat">Azm Desk</span><i></i></div><div class="d-app"><nav class="d-rail"><b>ع</b>${rail}</nav>
      <div class="d-main"><div class="d-head"><b>تسجيل الحضور</b><span><i></i>الماسح جاهز</span></div>
      <div class="d-scan">${ic('scan', 30)}<span>امسح الكارنيه… أو اكتب الاسم أو الموبايل</span><kbd>F2</kbd></div>
      <div class="d-res"><div class="d-rh">${ic('check', 40, 3)}<b>مسموح — أهلاً يا كريم</b><span>${N('6:42')} م</span></div>
      <div class="d-rb"><i class="d-ini lg">ك</i><div class="g"><div class="d-nm">كريم عادل</div><div class="d-code n">PG-0142</div><div class="d-f"><div><span>الباقة</span><b>${N(3)} شهور</b></div><div><span>بيخلص</span><b>باقي ${N(58)} يوم</b></div></div></div></div>
      <div class="d-ac"><span class="btn sec" style="border-radius:14px">صفحة العضو <kbd>F4</kbd></span></div></div></div>
      <aside class="d-side"><div class="d-sh"><b>حضور النهارده</b><b class="n">37</b></div>${row('كريم عادل', 'مسموح', '6:42', 'var(--up)')}${row('منى فؤاد', 'مسموح', '6:38', 'var(--up)')}${row('ياسين علاء', 'اترفض · خلص', '6:31', 'var(--err)')}${row('هنا سامح', 'مسموح', '6:24', 'var(--up)')}${row('عمر نبيل', 'مسموح', '6:19', 'var(--up)')}</aside></div></div>`;
  },
};
