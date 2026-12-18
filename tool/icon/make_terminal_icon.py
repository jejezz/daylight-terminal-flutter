#!/usr/bin/env python3
"""Daylight Terminal 아이콘을 그려서 모든 플랫폼 아이콘을 만든다.

    python3 tool/icon/make_terminal_icon.py

숯색 터미널 창(제목줄 + 초록 ">_") + 오른쪽 아래 고양이 발자국 도장. 그림은 이 파일이 직접 그린다
(고양이 원본 이미지가 필요 없다). 그린 글리프를 assets/icon/source_glyph.png(1024px)에 저장하고,
플랫폼별 크기·모양은 generate_icons.py의 함수를 그대로 쓴다. 다른 점은 둘이다:
  - 판(plate)은 보라 그라디언트 대신 크림색 단색이다.
  - Windows·Linux 아이콘은 판 없이 창 모양만 쓴다.
daylight-pdf-flutter의 tool/icon/make_pdf_icon.py와 같은 방식이다(conventions/icons.md "도장 방식").
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_icons as gi  # noqa: E402

SS = 4096            # 그리는 캔버스 (180 단위 좌표 → SS)
K = SS / 180
WHITE = (255, 255, 255, 255)
BODY = (0x1F, 0x23, 0x36, 255)
BAR = (0x33, 0x3A, 0x5C, 255)
RIM = (0x8C, 0x93, 0xB0, 255)   # 어두운 작업 표시줄에서도 윤곽이 보이게 하는 밝은 테두리
GREEN = (0x39, 0xD2, 0x6B, 255)
DOTS = ((0xFF, 0x5F, 0x57, 255), (0xFE, 0xBC, 0x2E, 255), (0x28, 0xC8, 0x40, 255))
CREAM = (0xF3, 0xEE, 0xE8)


def pts(*xy: float) -> list[tuple[float, float]]:
    return [(xy[i] * K, xy[i + 1] * K) for i in range(0, len(xy), 2)]


def circle(d, cx, cy, r, fill) -> None:
    d.ellipse(((cx - r) * K, (cy - r) * K, (cx + r) * K, (cy + r) * K), fill=fill)


def ellipse(d, cx, cy, rx, ry, rot, fill) -> None:
    a = math.radians(rot)
    poly = []
    for i in range(72):
        t = 2 * math.pi * i / 72
        x, y = rx * math.cos(t), ry * math.sin(t)
        poly.append(((cx + x * math.cos(a) - y * math.sin(a)) * K,
                     (cy + x * math.sin(a) + y * math.cos(a)) * K))
    d.polygon(poly, fill=fill)


def paw(d, cx, cy, s, fill) -> None:
    ellipse(d, cx, cy + 8 * s, 12 * s, 10 * s, 0, fill)
    for dx, dy, rot in ((-15, -4, -20), (-6, -14, 0), (6, -14, 0), (15, -4, 20)):
        ellipse(d, cx + dx * s, cy + dy * s, 4.5 * s, 6 * s, rot, fill)


def stroke(d, xy, w, fill) -> None:
    d.line(pts(*xy), fill=fill, width=round(w * K), joint='curve')
    for i in range(0, len(xy), 2):
        circle(d, xy[i], xy[i + 1], w / 2, fill)


STAMP_PX = 388.5     # 도장 바깥 지름(마스터 1024px 기준). daylight-pdf 아이콘의 값이며 모든 앱이 같다 (conventions/icons.md)


def draw_glyph() -> Image.Image:
    """도장 크기가 앱마다 같도록, 모양을 맞춰 키운 뒤의 도장 지름이 STAMP_PX가 되게 도장 배율을 조정한다."""
    sc = 1.0
    for _ in range(6):
        glyph, px = _draw(sc)
        if abs(px - STAMP_PX) < 0.5:
            break
        sc *= STAMP_PX / px
    return glyph


def _draw(sc: float) -> tuple[Image.Image, float]:
    page = Image.new('RGBA', (SS, SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(page)
    d.rounded_rectangle((10 * K, 24 * K, 170 * K, 156 * K), 16 * K, fill=BODY, outline=RIM, width=round(3 * K))
    d.rounded_rectangle((13 * K, 27 * K, 167 * K, 52 * K), 13 * K, fill=BAR)
    for cx, c in zip((26, 40, 54), DOTS):
        circle(d, cx, 40, 5, c)
    stroke(d, [38, 76, 66, 98, 38, 120], 11, GREEN)   # ">"
    stroke(d, [78, 126, 118, 126], 11, GREEN)         # "_"
    page = page.rotate(6, resample=Image.BICUBIC, center=(90 * K, 90 * K))  # -6° (반시계)

    d = ImageDraw.Draw(page)
    circle(d, 136, 140, 32 * sc, BODY)
    circle(d, 136, 140, 28 * sc, WHITE)
    paw(d, 136, 140 + 3 * sc, 0.8 * sc, BODY)
    art = page.crop(page.getbbox())
    scale = gi.MASTER / max(art.size)
    return (gi.centre(Image.new('RGBA', (gi.MASTER, gi.MASTER), (0, 0, 0, 0)), gi.fit(art, gi.MASTER)),
            64 * sc * K * scale)


def cream_plate(size: int) -> Image.Image:
    return Image.new('RGB', (size, size), CREAM)


def main() -> None:
    glyph = draw_glyph()
    gi.ICON_DIR.mkdir(parents=True, exist_ok=True)
    glyph.save(gi.ICON_DIR / 'source_glyph.png')
    print('glyph    assets/icon/source_glyph.png')

    gi.gradient = cream_plate      # 판 색: 크림 단색
    gi.MAC_GLYPH = 620             # 판(824) 안에서 창을 크게
    gi.DESKTOP_GLYPH_FRACTION = 0.80
    gi.WINDOWS_GLYPH_FRACTION = 1.0

    mac = gi.macos_icon(glyph)
    mac.save(gi.ICON_DIR / 'app_icon_1024.png')
    mac.resize((256, 256), Image.LANCZOS).save(gi.ICON_DIR / 'app_icon.png')
    print('master   assets/icon/app_icon_1024.png, app_icon.png (256)')
    gi.write_macos(mac)
    gi.write_windows(glyph)
    gi.write_linux(gi.centre(Image.new('RGBA', (gi.MASTER, gi.MASTER), (0, 0, 0, 0)),
                             gi.fit(glyph, gi.MASTER)))


if __name__ == '__main__':
    main()
