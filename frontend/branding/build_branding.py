#!/usr/bin/env python3
"""Génère les SVG de l'identité CineBook (diaphragme doré sur noir).

Usage : python3 branding/build_branding.py   (puis node branding/export.js pour les PNG)
"""
import math
from pathlib import Path

OUT = Path(__file__).parent / "svg"
OUT.mkdir(exist_ok=True)
BG = "#101214"
GRAD = ('<linearGradient id="g" x1="0.15" y1="0" x2="0.85" y2="1">'
        '<stop offset="0" stop-color="#F6E3B4"/><stop offset="0.45" stop-color="#D8B36D"/>'
        '<stop offset="1" stop-color="#9C7430"/></linearGradient>')


def aperture(r_open, gap, uid="a"):
    """Diaphragme à 6 lames, rayon extérieur 100, centré en (0,0)."""
    v = [(r_open * math.cos(math.radians(60 * i - 90)), r_open * math.sin(math.radians(60 * i - 90)))
         for i in range(6)]
    lines = []
    for i in range(6):
        (x0, y0), (x1, y1) = v[i - 1], v[i]
        dx, dy = x1 - x0, y1 - y0
        n = math.hypot(dx, dy)
        dx, dy = dx / n, dy / n
        lines.append(f'<line x1="{x0:.2f}" y1="{y0:.2f}" x2="{x0 + dx * 260:.2f}" y2="{y0 + dy * 260:.2f}"/>')
    hexa = " ".join(f"{x:.2f},{y:.2f}" for x, y in v)
    return (f'<clipPath id="c{uid}"><circle r="100"/></clipPath>'
            f'<g clip-path="url(#c{uid})"><circle r="100" fill="url(#g)"/>'
            f'<g stroke="{BG}" stroke-width="{gap}" stroke-linecap="butt">{"".join(lines)}</g>'
            f'<polygon points="{hexa}" fill="{BG}"/></g>')


def svg(size_box, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{size_box}">'
            f'<defs>{GRAD}</defs>{body}</svg>')


def write(name, content):
    (OUT / name).write_text(content, encoding="utf-8")


# Marque seule, fond transparent (utilisée par le widget Flutter et la doc)
write("logo-mark.svg", svg("-100 -100 200 200", aperture(36, 5)))
# Icône d'application : fond noir arrondi + marque (marges ~14 %)
write("icon.svg", svg("0 0 512 512",
     f'<rect width="512" height="512" rx="112" fill="{BG}"/>'
     f'<g transform="translate(256 256) scale(1.9)">{aperture(36, 5, "i")}</g>'))
# Icône maskable : fond plein, marque dans la zone sûre (≤ 60 % du côté)
write("icon-maskable.svg", svg("0 0 512 512",
     f'<rect width="512" height="512" fill="{BG}"/>'
     f'<g transform="translate(256 256) scale(1.45)">{aperture(36, 5, "m")}</g>'))
# Favicon : lames plus épaisses et ouverture plus grande pour rester lisible à 16 px
write("favicon.svg", svg("0 0 64 64",
     f'<rect width="64" height="64" rx="14" fill="{BG}"/>'
     f'<g transform="translate(32 32) scale(0.27)">{aperture(40, 11, "f")}</g>'))
