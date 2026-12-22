#!/usr/bin/env python3
"""Export the lake icon from the approved Claude Island mockup and the menu bar dial."""
import math, os, sys

BODY = "M100 286 C100 160 160 100 286 100 H738 C864 100 924 160 924 286 V738 C924 864 864 924 738 924 H286 C160 924 100 864 100 738 Z"

def arc(cx, cy, r, a0, a1):
    p = lambda a: (cx + r * math.cos(math.radians(a)), cy + r * math.sin(math.radians(a)))
    (x0, y0), (x1, y1) = p(a0), p(a1)
    large = 1 if (a1 - a0) % 360 > 180 else 0
    return f"M{x0:.1f} {y0:.1f} A{r} {r} 0 {large} 1 {x1:.1f} {y1:.1f}"

def icon():
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="sunset" x2="0" y2="1"><stop stop-color="#ffc18d"/><stop offset=".6" stop-color="#ffe6be"/></linearGradient>
    <linearGradient id="water" x2="0" y2="1"><stop stop-color="#508789"/><stop offset="1" stop-color="#0b3447"/></linearGradient>
    <clipPath id="tile"><path d="{BODY}"/></clipPath>
  </defs>
  <g clip-path="url(#tile)">
  <g transform="translate(100 100) scale(18.727273)">
  <rect width="44" height="44" fill="url(#sunset)"/>
  <circle cx="23" cy="16" r="9" fill="#fff8dc"/>
  <path d="M0 15 9 19 16 24 29 19 37 13 45 10V38H0Z" fill="#da8b61"/>
  <path d="M0 11 8 15 14 21 26 27H0Z" fill="#336572"/>
  <path d="M44 15 35 18 29 23 16 27H44Z" fill="#173e53"/>
  <path d="M0 25H44V44H0Z" fill="url(#water)"/>
  <path d="M2 26H34m-22 3h14m-7 3h12m-15 3h6" stroke="#ffdb9f" stroke-width="1.2" stroke-linecap="round"/>
  <path d="M0 26 11 32 19 35 26 39 44 34V44H0Z" fill="#113346"/>
  </g>
  </g>
  <path d="{BODY}" stroke="#fff" stroke-opacity=".35" fill="none" stroke-width="5"/>
</svg>
'''

def glyph():
    nx, ny = 9 + 5 * math.cos(math.radians(285)), 10 + 5 * math.sin(math.radians(285))
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18" width="18" height="18">
<g fill="none" stroke="#000" stroke-linecap="round">
<path d="{arc(9,10,7,135,405)}" stroke-opacity=".35" stroke-width="2"/>
<path d="{arc(9,10,7,135,305)}" stroke-width="2"/>
<line x1="9" y1="10" x2="{nx:.2f}" y2="{ny:.2f}" stroke-width="1.6"/>
</g>
<circle cx="9" cy="10" r="1.6" fill="#000"/>
</svg>
'''

out = sys.argv[1] if len(sys.argv) > 1 else "App/Art"
os.makedirs(out, exist_ok=True)
open(os.path.join(out, "AppIcon.svg"), "w").write(icon())
open(os.path.join(out, "MenuBarGlyph.svg"), "w").write(glyph())
print("wrote", out)
