// A loaded barbell drawn on a 2D canvas with a real camera (yaw, pitch, distance), so the
// plates slam in with perspective. No image and no 3D library. Units: 1 = 1 px at distance 1600.
const F = 1600;
function camera(c) { // {yaw,pitch,dist,x,y}: returns world -> [X, Y, scale]
  const cy = Math.cos(c.yaw), sy = Math.sin(c.yaw), cp = Math.cos(c.pitch), sp = Math.sin(c.pitch);
  return (x, y, z) => {
    const x1 = x * cy + z * sy, z1 = -x * sy + z * cy;
    const y2 = y * cp - z1 * sp, z2 = y * sp + z1 * cp;
    const s = F / (c.dist + z2);
    return [c.x + x1 * s, c.y + y2 * s, s, z2];
  };
}
const SEG = 72;
const mixc = (a, b, k) => `rgb(${a.map((v, i) => Math.round(lerp(v, b[i], clamp(k)))).join()})`;
function quad(g, a, b, c, d, col) {
  g.fillStyle = col; g.strokeStyle = col; g.lineWidth = .8;
  g.beginPath(); g.moveTo(a[0], a[1]); g.lineTo(b[0], b[1]); g.lineTo(c[0], c[1]); g.lineTo(d[0], d[1]); g.closePath(); g.fill(); g.stroke();
}
// ring zones of the visible face: [outer, inner, dark, light, metal]
const ZONES = [
  [1, .93, [24, 34, 28], [96, 118, 105], 0], [.93, .885, [22, 120, 60], [74, 222, 128], 0],
  [.885, .50, [9, 15, 12], [40, 54, 46], 0], [.50, .46, [22, 120, 60], [74, 222, 128], 0],
  [.46, .24, [16, 24, 20], [66, 82, 73], 0], [.24, .10, [92, 104, 98], [236, 244, 239], 1],
];
function plate(g, cam, x, R, th, dir, lit, spin = 0) { // dir: +1 right side, -1 left side
  const near = x - dir * th / 2, far = x + dir * th / 2;
  const pt = (px, r, a) => cam(px, r * Math.sin(a), r * Math.cos(a));
  const A = i => i / SEG * Math.PI * 2;
  for (let i = 0; i < SEG; i++) { // tread
    const a = A(i), b = A(i + 1), top = clamp(-Math.sin((a + b) / 2)), front = clamp(-Math.cos((a + b) / 2));
    if (cam(x, R * Math.sin(a), R * Math.cos(a))[3] > R * .75) continue;
    const k = .08 + .55 * top + .22 * front + lit * .35;
    quad(g, pt(near, R, a), pt(near, R, b), pt(far, R, b), pt(far, R, a), mixc([8, 13, 10], [150, 172, 160], k));
  }
  for (const [o, n, dark, light, metal] of ZONES) for (let i = 0; i < SEG; i++) {
    const a = A(i), b = A(i + 1), m = (a + b) / 2 + (metal ? spin : 0);
    const sheen = metal ? .5 + .5 * Math.cos(m * 4 + .6) : Math.pow(.5 + .5 * Math.cos(m * 2 + 1.1), 2) * .55 + clamp(-Math.sin(m)) * .3;
    quad(g, pt(near, R * o, a), pt(near, R * o, b), pt(near, R * n, b), pt(near, R * n, a), mixc(dark, light, sheen + lit * .5));
  }
}
function tube(g, cam, x0, x1, r, lit, steps = 14) {
  for (let i = 0; i < steps; i++) {
    const a = Math.PI + i / steps * Math.PI * 1.15 - .25, b = Math.PI + (i + 1) / steps * Math.PI * 1.15 - .25; // the half we see
    const pa = x => cam(x, r * Math.cos(a) * -1, r * Math.sin(a)), pb = x => cam(x, r * Math.cos(b) * -1, r * Math.sin(b));
    const k = Math.pow(Math.sin((i + .5) / steps * Math.PI), 1.6) * .75 + (i > steps * .55 && i < steps * .75 ? .25 : 0) + lit * .3;
    quad(g, pa(x0), pb(x0), pb(x1), pa(x1), mixc([26, 34, 30], [226, 238, 231], k));
  }
}
const PLATE = { x0: 470, th: 62, gap: 6, R: 330 };
const plateX = i => PLATE.x0 + 40 + i * (PLATE.th + PLATE.gap) + PLATE.th / 2;
// plates: [{off, lit, a}] off = distance still to travel outward
function barbell(g, cam, plates, lit = 0) {
  for (const d of [-1, 1]) {
    tube(g, cam, d * 470, d * 860, 27, lit);
    for (let i = plates.length - 1; i >= 0; i--) {
      const p = plates[i]; if (p.a <= 0) continue;
      const blur = p.v || 0; // motion ghosts
      for (let k = blur > 20 ? 4 : 0; k >= 0; k--) {
        g.globalAlpha = p.a * (k ? .13 : 1);
        plate(g, cam, d * (plateX(i) + p.off + k * blur * .35), PLATE.R, PLATE.th, d, p.lit, p.off * .01);
      }
      g.globalAlpha = 1;
    }
    tube(g, cam, d * 440, d * 476, 46, lit);
  }
  tube(g, cam, -470, 470, 19, lit);
}
