import math, colorsys, sys
from PIL import Image, ImageDraw, ImageFilter

out = sys.argv[1]
S = 4096                     # draw at 4x, downscale for anti-aliasing
F = S / 1024
def p(v): return v * F

def rounded_mask(size, radius):
    m = Image.new('L', (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size - 1, size - 1], radius, fill=255)
    return m

# Background: deep indigo radial gradient
bg = Image.new('RGB', (S, S))
small = Image.new('RGB', (256, 256))
px = small.load()
for y in range(256):
    for x in range(256):
        d = math.hypot(x - 128, y - 110) / 181
        t = min(1, d)
        c0, c1 = (38, 30, 72), (8, 8, 16)
        px[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))
bg = small.resize((S, S), Image.BICUBIC)

layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(layer)

# SD card body (notched corner, top-right)
cx, cy = 512, 540
w, h = 330, 420
l, t, r, b = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
notch = 80
body = [(p(l), p(t)), (p(r - notch), p(t)), (p(r), p(t + notch)), (p(r), p(b)), (p(l), p(b))]
# soft shadow
sh = Image.new('RGBA', (S, S), (0, 0, 0, 0))
ImageDraw.Draw(sh).polygon([(x + p(10), y + p(18)) for x, y in body], fill=(0, 0, 0, 170))
sh = sh.filter(ImageFilter.GaussianBlur(p(18)))
layer = Image.alpha_composite(layer, sh)
d = ImageDraw.Draw(layer)
d.polygon(body, fill=(30, 32, 44, 255))
d.line(body + [body[0], body[1]], fill=(255, 193, 7, 255), width=int(p(14)), joint='curve')
# gold contacts
for i in range(5):
    x0 = l + 40 + i * 44
    d.rounded_rectangle([p(x0), p(t + 34), p(x0 + 28), p(t + 112)], p(6), fill=(255, 196, 40, 255))

# Pixel grid on the card label: a tiny 6x5 "show" of lit pixels
for gy in range(5):
    for gx in range(6):
        hue = (gx * 0.09 + gy * 0.05) % 1
        rr, gg, bb = colorsys.hsv_to_rgb(hue, 0.85, 1)
        x = l + 62 + gx * 41
        y = t + 190 + gy * 41
        d.ellipse([p(x - 12), p(y - 12), p(x + 12), p(y + 12)], fill=(int(rr * 255), int(gg * 255), int(bb * 255), 255))

# Loop ring of glowing rainbow pixels with an arrow head
ring = Image.new('RGBA', (S, S), (0, 0, 0, 0))
rd = ImageDraw.Draw(ring)
R = 420
n = 44
start, sweep = -60, 300          # leave a gap for the arrowhead
pts = []
for i in range(n):
    a = math.radians(start + sweep * i / (n - 1))
    x, y = 512 + R * math.cos(a), 512 + R * math.sin(a)
    rr, gg, bb = colorsys.hsv_to_rgb(i / n, 0.9, 1)
    col = (int(rr * 255), int(gg * 255), int(bb * 255), 255)
    size = 15 + 9 * (i / (n - 1))   # pixels grow towards the head
    pts.append((x, y, size, col))
for x, y, s, col in pts:
    rd.ellipse([p(x - s), p(y - s), p(x + s), p(y + s)], fill=col)
# arrowhead at the end of the sweep, pointing clockwise
a = math.radians(start + sweep)
hx, hy = 512 + R * math.cos(a), 512 + R * math.sin(a)
tx, ty = -math.sin(a), math.cos(a)      # clockwise tangent
nx, ny = math.cos(a), math.sin(a)       # outward normal
tip = (hx + tx * 70, hy + ty * 70)
b1 = (hx + nx * 52 - tx * 6, hy + ny * 52 - ty * 6)
b2 = (hx - nx * 52 - tx * 6, hy - ny * 52 - ty * 6)
rd.polygon([(p(x), p(y)) for x, y in (tip, b1, b2)], fill=pts[-1][3])

glow = ring.filter(ImageFilter.GaussianBlur(p(22)))
layer = Image.alpha_composite(layer, glow)
layer = Image.alpha_composite(layer, glow)
layer = Image.alpha_composite(layer, ring)

img = bg.convert('RGBA')
img = Image.alpha_composite(img, layer)
mask = rounded_mask(S, int(p(200)))
final = Image.new('RGBA', (S, S), (0, 0, 0, 0))
final.paste(img, (0, 0), mask)
final = final.resize((1024, 1024), Image.LANCZOS)
final.save(out)
print('wrote', out)
