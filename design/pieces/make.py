#!/usr/bin/env python3
"""Blunderbook's own chess pieces: 12 SVGs built from stacked, outlined segments.

Every piece stands on the same plinth and carries the same collar, a single ruled line,
so the set reads as one family. Drawn on a 90 x 90 grid and cropped to the 80 x 80 the pieces fill.
usage: make.py <out-dir>   (writes wK.svg ... bP.svg and preview.html)
"""
import sys, os

OUT = sys.argv[1]
W = 2.8  # outline width

SIDES = {
    "w": dict(fill="#F4F0E6", stroke="#1D211F", accent="#1D211F"),
    "b": dict(fill="#2B302D", stroke="#0B0D0C", accent="#D9D5C8"),
}

PLINTH = '<rect x="19" y="69" width="52" height="11" rx="3.2"/>'


def collar(y, half):
    """A band between head and body, with the set's ruled line through it."""
    return (f'<rect x="{45 - half}" y="{y}" width="{half * 2}" height="6.5" rx="2.6"/>',
            f'<path d="M{45 - half + 4.5} {y + 3.25}H{45 + half - 4.5}"/>')


def skirt(top, half_top, half_bottom=17.5):
    """The flared lower body, from under a collar down to the plinth."""
    l, r = 45 - half_top, 45 + half_top
    bl, br = 45 - half_bottom, 45 + half_bottom
    return (f'<path d="M{l} {top}C{l + 1} {top + 9} {bl + 2} {top + 12} {bl} 69H{br}'
            f'C{br - 2} {top + 12} {r - 1} {top + 9} {r} {top}Z"/>')


def pawn():
    c, line = collar(40, 11.5)
    return [PLINTH, skirt(45, 6.5, 16.5), c, '<circle cx="45" cy="27.5" r="11.5"/>'], [line]


def rook():
    c, line = collar(33, 17)
    body = '<path d="M33 39.5L30.5 69H59.5L57 39.5Z"/>'
    top = '<path d="M24.5 33V15.5H33.5V21.5H40.5V15.5H49.5V21.5H56.5V15.5H65.5V33Z"/>'
    return [PLINTH, body, c, top], [line]


def bishop():
    c, line = collar(46, 12.5)
    mitre = '<path d="M45 13.5C37 20.5 32.5 28.5 32.5 35C32.5 41 36.5 46 45 46C53.5 46 57.5 41 57.5 35C57.5 28.5 53 20.5 45 13.5Z"/>'
    ball = '<circle cx="45" cy="10.5" r="4"/>'
    cut = '<path d="M47.5 24.5L40.5 34.5"/>'
    return [PLINTH, skirt(51, 7, 17), c, mitre, ball], [line, cut]


def queen():
    c, line = collar(52, 16)
    crown = ('<path d="M21.5 27L30.5 42.5L33 21L40 40.5L45 17L50 40.5L57 21L59.5 42.5L68.5 27'
             'L60.5 52H29.5Z"/>')
    balls = "".join(f'<circle cx="{x}" cy="{y}" r="3.7"/>'
                    for x, y in ((21.5, 25), (33, 19), (45, 14.5), (57, 19), (68.5, 25)))
    return [PLINTH, skirt(57, 11, 18), c, crown, balls], [line]


def king():
    c, line = collar(51, 16)
    cup = '<path d="M27.5 31.5C27.5 26 34 23.5 45 23.5C56 23.5 62.5 26 62.5 31.5L58.5 51H31.5Z"/>'
    cross = '<path d="M42.3 5.5H47.7V10.8H53.5V16.2H47.7V23.5H42.3V16.2H36.5V10.8H42.3Z"/>'
    arc = '<path d="M34.5 34.5C40.5 32 49.5 32 55.5 34.5"/>'
    return [PLINTH, skirt(56, 11, 18), c, cross, cup], [line, arc]


def knight():
    # A horse's head in profile, facing left: one angular silhouette, ear to chest.
    head = ('<path d="M61.5 69C63.5 51 60.5 31.5 46.5 17.5L43 8L37 18.5'
            'C28 23.5 20.5 35.5 16.5 46.5L17.5 53.5C20.5 56.5 25 56 27.5 53L37.5 46.5'
            'C38.5 53.5 34.5 60.5 28.5 69Z"/>')
    eye = '<circle cx="33.5" cy="30" r="1.9"/>'
    mane = '<path d="M49 27C53.5 35 55.5 44 55.5 53"/>'
    nostril = '<path d="M20.5 48.5L22.5 47"/>'
    return [PLINTH, head], [mane, nostril, ("dot", eye)]


KINDS = {"K": king, "Q": queen, "R": rook, "B": bishop, "N": knight, "P": pawn}


def svg(side, kind):
    s = SIDES[side]
    segments, accents = KINDS[kind]()
    lines, dots = [], []
    for a in accents:
        (dots if isinstance(a, tuple) else lines).append(a[1] if isinstance(a, tuple) else a)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="80" height="80" viewBox="5 2 80 80">'
        f'<g fill="{s["fill"]}" stroke="{s["stroke"]}" stroke-width="{W}" stroke-linejoin="round" stroke-linecap="round">'
        + "".join(segments) + "</g>"
        f'<g fill="none" stroke="{s["accent"]}" stroke-width="2" stroke-linecap="round">' + "".join(lines) + "</g>"
        f'<g fill="{s["accent"]}">' + "".join(dots) + "</g>"
        "</svg>")


os.makedirs(OUT, exist_ok=True)
for side in SIDES:
    for kind in KINDS:
        with open(os.path.join(OUT, f"{side}{kind}.svg"), "w") as f:
            f.write(svg(side, kind))

# Preview: every piece on both square colours, large, and a full board at list size.
order = "KQRBNP"
cells = []
for size in (96, 44, 22, 11):
    for side in "wb":
        row = "".join(
            f'<div style="width:{size}px;height:{size}px;background:{"#C8CBC4" if (i + (side == "b")) % 2 == 0 else "#6B7A70"}">'
            f'<img src="{side}{k}.svg" width="{size}" height="{size}"></div>' for i, k in enumerate(order))
        row2 = "".join(
            f'<div style="width:{size}px;height:{size}px;background:{"#6B7A70" if (i + (side == "b")) % 2 == 0 else "#C8CBC4"}">'
            f'<img src="{side}{k}.svg" width="{size}" height="{size}"></div>' for i, k in enumerate(order))
        cells.append(f'<div style="display:flex">{row}<div style="width:16px"></div>{row2}</div>')
start = ["bR bN bB bQ bK bB bN bR".split(), ["bP"] * 8, [""] * 8, [""] * 8, [""] * 8, [""] * 8, ["wP"] * 8,
         "wR wN wB wQ wK wB wN wR".split()]


def board(sq):
    out = '<div style="display:inline-block;margin:12px 12px 0 0;vertical-align:top">'
    for r, rank in enumerate(start):
        out += '<div style="display:flex">'
        for c, p in enumerate(rank):
            bg = "#C8CBC4" if (r + c) % 2 == 0 else "#6B7A70"
            img = f'<img src="{p}.svg" width="{sq}" height="{sq}">' if p else ""
            out += f'<div style="width:{sq}px;height:{sq}px;background:{bg}">{img}</div>'
        out += "</div>"
    return out + "</div>"


html = ('<html><body style="margin:16px;background:#0E0F0E">' + "".join(cells)
        + board(46) + board(10.75) + "</body></html>")
with open(os.path.join(OUT, "preview.html"), "w") as f:
    f.write(html)
