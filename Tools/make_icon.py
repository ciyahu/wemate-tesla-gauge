"""生成 Wemate App 图标（1024×1024，不透明）：深色底上一块圆形仪表，红区、刻度、红色指针，中间 W。
用法：python Tools/make_icon.py   （需要 Pillow、numpy）
"""
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

S = 1024
SS = 3                      # 超采样抗锯齿
N = S * SS
C = N / 2
OUT = os.path.join(os.path.dirname(__file__), "..", "App", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png")

A0, SWEEP = 225.0, 270.0    # 0 在左下，顺时针扫 270°
RED_FROM = 0.78             # 最后 22% 是红区


def ang(t):                 # t∈[0,1] → 数学角（度，逆时针为正，y 向上）
    return math.radians(A0 - SWEEP * t)


def pt(r, a):
    return (C + r * math.cos(a), C - r * math.sin(a))


# 底：中心略亮的深蓝黑径向渐变
yy, xx = np.mgrid[0:N, 0:N]
d = np.hypot(xx - C, yy - C * 0.92) / (N * 0.75)
base = np.clip(1 - d, 0, 1) ** 1.6
bg = np.stack([14 + 22 * base, 16 + 24 * base, 22 + 30 * base], -1).astype(np.uint8)
img = Image.fromarray(bg, "RGB")
dr = ImageDraw.Draw(img)

R_OUT, R_TICK = N * 0.40, N * 0.355
# 外圈细环
dr.ellipse([C - R_OUT, C - R_OUT, C + R_OUT, C + R_OUT], outline=(70, 78, 92), width=int(N * 0.010))

# 红区：一段粗弧
box = [C - R_TICK, C - R_TICK, C + R_TICK, C + R_TICK]
a_from = -math.degrees(ang(RED_FROM))
a_to = -math.degrees(ang(1.0))
dr.arc(box, start=a_from, end=a_to, fill=(232, 51, 51), width=int(N * 0.045))

# 刻度：11 条长、中间短
for i in range(41):
    t = i / 40
    a = ang(t)
    big = i % 4 == 0
    r1 = R_TICK - (N * 0.075 if big else N * 0.040)
    col = (255, 255, 255) if t < RED_FROM - 1e-6 else (255, 210, 210)
    w = int(N * (0.014 if big else 0.007))
    dr.line([pt(r1, a), pt(R_TICK - N * 0.004, a)], fill=col, width=w)

# W 字样（中心偏下）
font = None
for f in ("C:/Windows/Fonts/arialbd.ttf", "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
          "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"):
    if os.path.exists(f):
        font = ImageFont.truetype(f, int(N * 0.20))
        break
if font is None:
    font = ImageFont.load_default()
dr.text((C, C + N * 0.20), "W", font=font, fill=(235, 238, 244), anchor="mm")

# 指针：从中心指向约 62% 处，带辉光
a = ang(0.62)
tip = pt(R_TICK - N * 0.02, a)
tail = pt(-N * 0.035, a)
nx, ny = -math.sin(a), -math.cos(a)        # 屏幕坐标下的法向


def needle_poly(half_root, half_tip):
    return [
        (tail[0] + nx * half_root, tail[1] + ny * half_root),
        (tip[0] + nx * half_tip, tip[1] + ny * half_tip),
        (tip[0] - nx * half_tip, tip[1] - ny * half_tip),
        (tail[0] - nx * half_root, tail[1] - ny * half_root),
    ]


glow = Image.new("RGB", (N, N), (0, 0, 0))
ImageDraw.Draw(glow).polygon(needle_poly(N * 0.030, N * 0.012), fill=(255, 40, 40))
glow = glow.filter(ImageFilter.GaussianBlur(N * 0.025))
img = Image.fromarray(np.clip(np.asarray(img, np.int32) + np.asarray(glow, np.int32) * 0.55, 0, 255).astype(np.uint8))
dr = ImageDraw.Draw(img)
dr.polygon(needle_poly(N * 0.020, N * 0.006), fill=(240, 48, 48))
# 中心轴
rc = N * 0.055
dr.ellipse([C - rc, C - rc, C + rc, C + rc], fill=(36, 40, 48), outline=(240, 48, 48), width=int(N * 0.012))

img = img.resize((S, S), Image.LANCZOS)
img.save(OUT)
print("写好", os.path.abspath(OUT))
