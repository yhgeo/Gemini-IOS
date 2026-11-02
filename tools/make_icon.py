#!/usr/bin/env python3
"""生成 App 图标：Gemini 风格的对角渐变背景 + 白色四角星（sparkle）。

用法:
    python make_icon.py [输出路径，默认 Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png]
"""
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageOps

SIZE = 1024
SS = 4  # 超采样倍数（抗锯齿）

# Gemini 品牌渐变三色：蓝 -> 紫 -> 粉
BLUE = (66, 133, 244)
PURPLE = (155, 114, 203)
PINK = (234, 106, 128)


def gradient(size: int) -> Image.Image:
    """左上->右下 对角三色渐变。"""
    v = Image.linear_gradient("L").resize((size, size))
    h = v.transpose(Image.ROTATE_90)
    diag = ImageChops.add(v, h, scale=2.0)  # (x + y) / 2
    return ImageOps.colorize(diag, black=BLUE, mid=PURPLE, white=PINK, midpoint=120)


def star_path(cx: float, cy: float, r: float) -> list:
    """四角星轮廓：四个顶点 N/E/S/W，象限间用二次贝塞尔曲线内凹。"""
    pts = []
    k = 0.16  # 控制点内收比例，越小越尖
    corners = [(0, -r), (r, 0), (0, r), (-r, 0)]  # N E S W
    for i in range(4):
        p0 = corners[i]
        p1 = corners[(i + 1) % 4]
        # 控制点取相邻两顶点方向的对角内侧，形成内凹弧
        ctrl = (k * r * (1 if (p0[0] + p1[0]) > 0 else -1) if p0[1] == p1[1] != 0 else k * r * 0, 0)
        # 简化：控制点固定为 (0,0) 附近按象限偏移
        ctrl = (
            k * r if p0[0] >= 0 and p1[0] >= 0 else (k * r if p0[0] <= 0 and p1[0] <= 0 else 0),
            k * r if p0[1] >= 0 and p1[1] >= 0 else (k * r if p0[1] <= 0 and p1[1] <= 0 else 0),
        )
        for s in range(33):
            t = s / 32.0
            mt = 1 - t
            x = mt * mt * p0[0] + 2 * mt * t * ctrl[0] + t * t * p1[0]
            y = mt * mt * p0[1] + 2 * mt * t * ctrl[1] + t * t * p1[1]
            pts.append((cx + x, cy + y))
    return pts


def main() -> None:
    out = sys.argv[1] if len(sys.argv) > 1 else \
        os.path.join("Resources", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")

    big = SIZE * SS
    img = gradient(big).convert("RGBA")

    star = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(star)
    r = big * 0.31
    d.polygon(star_path(big / 2, big / 2, r), fill=(255, 255, 255, 255))

    img = Image.alpha_composite(img, star)
    img = img.resize((SIZE, SIZE), Image.LANCZOS).convert("RGB")

    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, "PNG")
    print(f"图标已生成: {out} ({SIZE}x{SIZE})")


if __name__ == "__main__":
    main()
