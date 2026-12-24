// node render.js cues <film> <out.json> | node render.js video <a|b|trainee|coach|gym|desk> <out.mp4> <from> <to> | node render.js still <…> <t,t,..>   (a, b: the master with that intro)
const { chromium } = require('playwright');
const { spawn } = require('child_process');
const path = require('path');
(async () => {
  const [, , mode, v, a, b, c] = process.argv;
  const br = await chromium.launch({ args: ['--allow-file-access-from-files', '--font-render-hinting=none'] });
  const tall = v.length > 1 && v !== 'demo', page = await br.newPage({ viewport: tall ? { width: 1080, height: 1920 } : { width: 1920, height: 1080 } });
  page.on('console', m => console.log('console:', m.text())); page.on('pageerror', e => { console.log('pageerror:', e.message); process.exitCode = 1; });
  await page.goto(`file://${path.resolve(__dirname, 'index.html')}?v=${v.length > 1 ? 'b' : v}&film=${v.length > 1 ? v : 'master'}${mode === 'cover' ? '&cover=1' : ''}`); await page.evaluate(() => window.__ready);
  if (mode === 'cover') await page.screenshot({ path: a, type: 'jpeg', quality: 94 });
  else if (mode === 'cues') { const c = await page.evaluate(() => __cues()); require('fs').writeFileSync(a, JSON.stringify(c)); console.log(v, c.len, c.events.length); }
  else if (mode === 'still') for (const t of a.split(',')) { await page.evaluate(t => __seek(t), +t); await page.screenshot({ path: `${process.env.STILLS || 'stills'}/${v}_${(+t).toFixed(3)}.jpg`, type: 'jpeg', quality: 88 }); }
  else {
    const f0 = Math.round(b * 30), f1 = Math.round(c * 30);
    const ff = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', '30', '-c:v', 'mjpeg', '-i', '-', '-c:v', 'libx264', '-preset', 'medium', '-crf', '17', '-pix_fmt', 'yuv420p', '-r', '30', a], { stdio: ['pipe', 'inherit', 'inherit'] });
    for (let f = f0; f < f1; f++) { await page.evaluate(t => __seek(t), f / 30); if (!ff.stdin.write(await page.screenshot({ type: 'jpeg', quality: 95 }))) await new Promise(r => ff.stdin.once('drain', r)); }
    ff.stdin.end(); await new Promise(r => ff.on('close', r));
  }
  await br.close();
})();
