#!/usr/bin/python3
# Writes Orby's app icon at each size the elementary HIG asks for. Each size has its own geometry, on whole or half
# pixels, so none is a scaled copy of another. Colours are from the elementary brand palette.
#
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-FileCopyrightText: 2026 Orbylis Desktop
import os

B100, B300, B500, B700, B900 = "#8cd5ff", "#64baff", "#3689e6", "#0d52bf", "#002e99"
GRAPE300, GRAPE700, MINT100, BUBBLE100 = "#cd9ef7", "#7239b3", "#89ffdd", "#fe9ab8"

# canvas, orb (cx, cy, r), voice bars (width, [(x, half height)]), orbit (rx, ry, width) and moon (x, y, r), shadow (y, h)
SIZES = {
    16: dict(orb=(8, 8, 6.5), bar=(2, [(5, 1), (8, 3), (11, 1)]), orbit=None, moon=None, shadow=(13.5, 2)),
    24: dict(orb=(12, 11.5, 9.5), bar=(2, [(8, 1.5), (12, 4.5), (16, 1.5)]), orbit=None, moon=None, shadow=(19.5, 3)),
    32: dict(orb=(16, 16, 12.5), bar=(2, [(12, 2), (16, 5), (20, 2)]),
             orbit=(15, 5, 1.5), moon=(27, 15, 2), shadow=(27, 3)),
    48: dict(orb=(24, 24, 19), bar=(3, [(14, 2), (19, 5.5), (24, 8.5), (29, 5.5), (34, 2)]),
             orbit=(22.5, 7.5, 2), moon=(40.5, 23, 3), shadow=(41, 4)),
    64: dict(orb=(32, 32, 26), bar=(4, [(19, 2), (25.5, 7), (32, 11), (38.5, 7), (45, 2)]),
             orbit=(30, 10, 2.5), moon=(53.5, 31, 4), shadow=(55.5, 6)),
    128: dict(orb=(64, 65, 52), bar=(7, [(40, 4), (52, 13), (64, 22), (76, 13), (88, 4)]),
              orbit=(60, 20, 4.5), moon=(107, 63, 7.5), shadow=(113, 10)),
}
TILT = -18


def icon(size, orb, bar, orbit, moon, shadow):
    cx, cy, r = orb
    width, bars = bar
    y, h = shadow
    left, right = cx - r * 0.65, cx + r * 0.65
    voice = "".join(f'<path d="M{x} {cy - half}v{2 * half}"/>' for x, half in bars)
    out = [f"""<?xml version="1.0" encoding="UTF-8"?>
<!-- SPDX-License-Identifier: GPL-3.0-or-later; SPDX-FileCopyrightText: 2026 Orbylis Desktop. From generate.py -->
<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 {size} {size}">
  <defs>
    <radialGradient id="body" cx="0.5" cy="0.12" r="0.95">
      <stop offset="0" stop-color="{B100}"/>
      <stop offset="0.26" stop-color="{B300}"/>
      <stop offset="0.66" stop-color="{B500}"/>
      <stop offset="1" stop-color="{B700}"/>
    </radialGradient>
    <linearGradient id="edge" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#fff"/>
      <stop offset="0.12" stop-color="#fff" stop-opacity="0.24"/>
      <stop offset="0.9" stop-color="#fff" stop-opacity="0.16"/>
      <stop offset="1" stop-color="#fff" stop-opacity="0.45"/>
    </linearGradient>
    <linearGradient id="ring" gradientUnits="userSpaceOnUse" x1="0" y1="0" x2="{size}" y2="0">
      <stop offset="0" stop-color="{MINT100}"/>
      <stop offset="0.55" stop-color="{GRAPE300}"/>
      <stop offset="1" stop-color="{BUBBLE100}"/>
    </linearGradient>
    <linearGradient id="floor" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-opacity="0"/>
      <stop offset="0.5" stop-opacity="0.6"/>
      <stop offset="1" stop-opacity="0"/>
    </linearGradient>
    <radialGradient id="left" gradientUnits="objectBoundingBox" cx="1" cy="0.5" r="1">
      <stop offset="0" stop-opacity="0.6"/><stop offset="0.5" stop-opacity="0"/>
    </radialGradient>
    <radialGradient id="right" gradientUnits="objectBoundingBox" cx="0" cy="0.5" r="1">
      <stop offset="0" stop-opacity="0.6"/><stop offset="0.5" stop-opacity="0"/>
    </radialGradient>
  </defs>
  <g opacity="0.6">
    <rect x="{left}" y="{y}" width="{right - left}" height="{h}" fill="url(#floor)"/>
    <rect x="{left - h / 2}" y="{y}" width="{h / 2}" height="{h}" fill="url(#left)"/>
    <rect x="{right}" y="{y}" width="{h / 2}" height="{h}" fill="url(#right)"/>
  </g>"""]
    if orbit:
        rx, ry, w = orbit
        arc = f'transform="rotate({TILT} {cx} {cy})" fill="none" stroke-linecap="round"'
        back = f"M{cx - rx} {cy}A{rx} {ry} 0 0 1 {cx + rx} {cy}"
        front = f"M{cx + rx} {cy}A{rx} {ry} 0 0 1 {cx - rx} {cy}"
        # The far half passes behind the orb, with the same darker outline the near half has
        out.append(f'  <path d="{back}" {arc} stroke="{GRAPE700}" stroke-opacity="0.6" stroke-width="{w + 2}" style="stroke-linecap:butt"/>')
        out.append(f'  <path d="{back}" {arc} stroke="url(#ring)" stroke-width="{w}"/>')
    out.append(f"""  <circle cx="{cx}" cy="{cy}" r="{r}" fill="url(#body)"/>
  <circle cx="{cx}" cy="{cy}" r="{r}" fill="none" stroke="{B900}" stroke-opacity="0.6" stroke-width="1"/>
  <circle cx="{cx}" cy="{cy}" r="{r - 1}" fill="none" stroke="url(#edge)" stroke-width="1"/>
  <g fill="none" stroke-linecap="round">
    <g stroke="#000" stroke-opacity="0.07" stroke-width="{width + 2}" transform="translate(0 1)">{voice}</g>
    <g stroke="#000" stroke-opacity="0.15" stroke-width="{width}" transform="translate(0 1)">{voice}</g>
    <g stroke="#fff" stroke-width="{width}">{voice}</g>
  </g>""")
    if orbit:
        out.append(f'  <path d="{front}" {arc} stroke="{GRAPE700}" stroke-opacity="0.6" stroke-width="{w + 2}"/>')
        out.append(f'  <path d="{front}" {arc} stroke="url(#ring)" stroke-width="{w}"/>')
        mx, my, mr = moon
        out.append(f'  <circle cx="{mx}" cy="{my}" r="{mr}" fill="#fafafa" stroke="{GRAPE700}" stroke-opacity="0.6"/>')
    out.append("</svg>\n")
    return "\n".join(out)


here = os.path.dirname(os.path.abspath(__file__))
for size, shape in SIZES.items():
    with open(os.path.join(here, f"{size}.svg"), "w") as f:
        f.write(icon(size, **shape))
