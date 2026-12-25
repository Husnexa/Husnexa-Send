"""Draws every Husnexa Send icon. Run from the project folder: py -3.11 tools/make_icons.py"""
from PIL import Image, ImageDraw, ImageChops
S = 2048

def grad(size, a, b, horizontal=True):
    g = Image.linear_gradient('L')
    if horizontal: g = g.rotate(90)
    g = g.resize(size)
    return Image.composite(Image.new('RGB', size, b), Image.new('RGB', size, a), g).convert('RGBA')

def arrow(cy, right, k):
    m = Image.new('L', (S, S), 0); d = ImageDraw.Draw(m); c = S / 2
    f = (lambda x: c + x * k) if right else (lambda x: c - x * k)
    y = lambda v: c + (cy + v) * k
    w = int(150 * k); r = w / 2
    def seg(p, q):
        d.line([p, q], fill=255, width=w)
        for px, py in (p, q): d.ellipse([px - r, py - r, px + r, py + r], fill=255)
    seg((f(-520), y(0)), (f(520), y(0)))
    seg((f(270), y(-240)), (f(520), y(0)))
    seg((f(270), y(240)), (f(520), y(0)))
    return m

def glyphs(k): return arrow(-300, True, k), arrow(300, False, k)

def colored(k):
    top, bot = glyphs(k); out = Image.new('RGBA', (S, S))
    out.paste(grad((S, S), (255, 255, 255), (176, 186, 204), False), (0, 0), top)
    out.paste(grad((S, S), (0, 224, 255), (0, 96, 255)), (0, 0), bot)
    return out

def rounded(inset, rad):
    m = Image.new('L', (S, S), 0)
    ImageDraw.Draw(m).rounded_rectangle([inset, inset, S - inset - 1, S - inset - 1], rad, fill=255); return m

def app_icon(circle=False):
    out = Image.new('RGBA', (S, S))
    r = S // 2 if circle else 430
    out.paste(grad((S, S), (0, 214, 245), (0, 66, 226)), (0, 0), rounded(0, r))
    out.paste(grad((S, S), (10, 42, 100), (0, 3, 14), False), (0, 0), rounded(56, r - 56))
    return Image.alpha_composite(out, colored(1.0 if circle else 1.12))

def mono(k, rgb):
    a, b = glyphs(k); out = Image.new('RGBA', (S, S), rgb + (0,)); out.putalpha(ImageChops.lighter(a, b)); return out

def save(img, path, n): img.resize((n, n), Image.LANCZOS).save(path)

icon, icon_round = app_icon(), app_icon(True)
sizes = [(n, n) for n in (16, 24, 32, 48, 64, 128, 256)]
icon.resize((256, 256), Image.LANCZOS).save('husnexa/windows/runner/resources/app_icon.ico', sizes=sizes)
res = 'husnexa/android/app/src/main/res/'
fg, mn = colored(0.62), mono(0.62, (255, 255, 255))
for d, k in (('mdpi', 1), ('hdpi', 1.5), ('xhdpi', 2), ('xxhdpi', 3), ('xxxhdpi', 4)):
    b = f'{res}mipmap-{d}/ic_launcher'
    save(icon, b + '.png', int(48 * k)); save(fg, b + '_foreground.png', int(108 * k))
    save(mn, b + '_monochrome.png', int(108 * k))
save(icon_round, res + 'mipmap-xxxhdpi/ic_launcher_round.png', 192)
