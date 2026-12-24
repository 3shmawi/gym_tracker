"""Two drawn stand-ins for photos: a neutral body outline and a press machine, and a barcode and two QR-like patterns that lead nowhere (no real person, gym or code)."""
from PIL import Image, ImageDraw, ImageFilter
S = 3
im = Image.new('RGB', (300 * S, 400 * S), (38, 50, 44)); d = ImageDraw.Draw(im)
q = lambda *p: [v * S for v in p]
c = (122, 138, 128)
d.ellipse(q(128, 40, 172, 96), fill=c)
d.rounded_rectangle(q(140, 88, 160, 116), 8 * S, fill=c)
d.polygon(q(96, 118, 204, 118, 186, 232, 114, 232), fill=c)
for x in (84, 194): d.rounded_rectangle(q(x, 118, x + 22, 236), 11 * S, fill=c)
for x in (114, 152): d.rounded_rectangle(q(x, 222, x + 34, 380), 14 * S, fill=c)
im.filter(ImageFilter.GaussianBlur(4)).resize((600, 800)).save('build/img/pose.jpg', quality=90)
im = Image.new('RGB', (1200, 900), (30, 40, 35)); d = ImageDraw.Draw(im); m = (150, 164, 156); g = (34, 197, 94)
d.rectangle((0, 760, 1200, 900), fill=(22, 30, 26))
for r in ((250, 140, 290, 770), (900, 140, 940, 770), (250, 140, 940, 180), (420, 560, 760, 610), (420, 260, 480, 610)): d.rounded_rectangle(r, 14, fill=m)
d.line((480, 330, 780, 330), fill=g, width=26); d.line((780, 250, 780, 430), fill=g, width=26)
for k in range(8): d.rounded_rectangle((850, 470 + k * 34, 990, 498 + k * 34), 6, fill=(90, 104, 96))
im.save('build/img/machine.png')
import random
def qr(seed, out):  # finder squares and random cells: looks like a QR code, holds no data
    r = random.Random(seed); im = Image.new('RGB', (25, 25), 'white')
    for x in range(25):
        for y in range(25):
            if r.random() < .48: im.putpixel((x, y), (0, 0, 0))
    for cx, cy in ((3, 3), (21, 3), (3, 21)):
        for x in range(25):
            for y in range(25):
                d = max(abs(x - cx), abs(y - cy))
                if d <= 4: im.putpixel((x, y), (0, 0, 0) if d in (0, 1, 3) else (255, 255, 255))
    im.resize((500, 500), Image.NEAREST).save(out)
qr(1, 'build/img/qr1.png'); qr(2, 'build/img/qr2.png')
r = random.Random(3); im = Image.new('RGB', (190, 40), 'white'); d = ImageDraw.Draw(im); x = 2
while x < 184: w = r.choice((1, 1, 2, 3)); d.rectangle((x, 0, x + w - 1, 40), fill='black'); x += w + r.choice((1, 1, 2, 3))
im.resize((950, 200), Image.NEAREST).save('build/img/barcode.png')
