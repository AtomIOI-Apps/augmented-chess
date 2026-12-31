#!/usr/bin/env python3
"""Draws the six flat pieces and writes App/Sources/Features/Match/FlatPieceShapes.swift (or an SVG sheet: --svg=FILE).

A piece is a list of layers on a grid of 45 by 45: body and trim are filled shapes, line and dent are drawn on top.
"""
import os
import sys

MID = 22.5


def curve(points, close=True, mirrored=True):
    """A smooth outline; a point given twice stays a corner. Mirrored: points are the right half (distance, y), top to bottom."""
    if mirrored:
        p = [(MID + x, y) for x, y in points] + [(MID - x, y) for x, y in reversed(points)]
        if points[0][0] == 0:
            p = p[:-1]
    else:
        p = list(points)
    corner, q = [], []
    for a in p:
        if q and q[-1] == a:
            corner[-1] = True
        else:
            q.append(a); corner.append(False)
    n = len(q)
    out = f"M{q[0][0]:.2f} {q[0][1]:.2f}"
    for i in range(n if close else n - 1):
        a, b = q[i], q[(i+1) % n]
        before, after = q[(i-1) % n], q[(i+2) % n]
        if not close:
            before = q[i-1] if i else a
            after = q[i+2] if i + 2 < n else b
        ta = (0, 0) if corner[i] else ((b[0]-before[0])/6, (b[1]-before[1])/6)
        tb = (0, 0) if corner[(i+1) % n] else ((after[0]-a[0])/6, (after[1]-a[1])/6)
        # Long handles beside a short stretch would make a loop.
        d = ((b[0]-a[0])**2 + (b[1]-a[1])**2) ** .5
        def held(t):
            l = (t[0]**2 + t[1]**2) ** .5
            k = min(1, d * .42 / l) if l else 0
            return t[0]*k, t[1]*k
        ta, tb = held(ta), held(tb)
        out += f"C{a[0]+ta[0]:.2f} {a[1]+ta[1]:.2f} {b[0]-tb[0]:.2f} {b[1]-tb[1]:.2f} {b[0]:.2f} {b[1]:.2f}"
    return out + ("Z" if close else "")


def circle(x, y, r):
    k = r * .5523
    return (f"M{x+r:.2f} {y:.2f}C{x+r:.2f} {y+k:.2f} {x+k:.2f} {y+r:.2f} {x:.2f} {y+r:.2f}"
            f"C{x-k:.2f} {y+r:.2f} {x-r:.2f} {y+k:.2f} {x-r:.2f} {y:.2f}C{x-r:.2f} {y-k:.2f} {x-k:.2f} {y-r:.2f} {x:.2f} {y-r:.2f}"
            f"C{x+k:.2f} {y-r:.2f} {x+r:.2f} {y-k:.2f} {x+r:.2f} {y:.2f}Z")


def bar(half, top, bottom, r=None):
    r = min(half, (bottom - top) / 2) if r is None else r
    k = r * .45
    l, h = MID - half, MID + half
    return (f"M{l+r:.2f} {top:.2f}L{h-r:.2f} {top:.2f}C{h-k:.2f} {top:.2f} {h:.2f} {top+k:.2f} {h:.2f} {top+r:.2f}L{h:.2f} {bottom-r:.2f}"
            f"C{h:.2f} {bottom-k:.2f} {h-k:.2f} {bottom:.2f} {h-r:.2f} {bottom:.2f}L{l+r:.2f} {bottom:.2f}"
            f"C{l+k:.2f} {bottom:.2f} {l:.2f} {bottom-k:.2f} {l:.2f} {bottom-r:.2f}L{l:.2f} {top+r:.2f}C{l:.2f} {top+k:.2f} {l+k:.2f} {top:.2f} {l+r:.2f} {top:.2f}Z")


def poly(points):
    return "M" + "L".join(f"{x:.2f} {y:.2f}" for x, y in points) + "Z"


def foot(half, top=35.6):
    return [("body", bar(half, top + 1.6, 41.2, 1.9)), ("trim", bar(half - 2.0, top, top + 2.2))]


PAWN = [
    ("body", curve([(3.2, 21.5), (3.2, 21.5), (4.0, 27.0), (8.6, 34.0), (9.6, 37.6), (9.6, 37.6)])),
    ("body", bar(11.2, 36.6, 41.2, 1.9)),
    ("body", circle(MID, 15.6, 6.4)),
    ("trim", bar(6.6, 21.3, 24.0)),
]
ROOK = [
    ("body", curve([(7.6, 18.2), (7.6, 18.2), (7.4, 25.0), (9.4, 32.5), (11.0, 36.4), (11.0, 36.4)])),
    ("body", poly([(10.6, 7.6), (16.2, 7.6), (16.2, 11.4), (19.7, 11.4), (19.7, 7.6), (25.3, 7.6), (25.3, 11.4), (28.8, 11.4),
                   (28.8, 7.6), (34.4, 7.6), (34.4, 14.6), (31.4, 18.4), (13.6, 18.4), (10.6, 14.6)])),
    ("trim", bar(9.6, 17.4, 20.0)),
] + foot(13.6)
BISHOP = [
    ("body", curve([(4.0, 26.5), (4.0, 26.5), (5.2, 31.0), (9.6, 36.4), (9.6, 36.4)])),
    ("body", curve([(0, 6.9), (4.2, 10.6), (8.1, 16.6), (7.9, 21.6), (5.0, 26.0), (5.0, 26.0)])),
    ("trim", circle(MID, 5.7, 2.35)),
    ("trim", bar(7.4, 24.9, 27.6)),
    ("dent", "M27.30 13.20L23.40 18.60"),
] + foot(12.6)
QUEEN = [
    ("body", curve([(6.4, 27.0), (6.4, 27.0), (7.6, 32.0), (10.4, 36.4), (10.4, 36.4)])),
    ("body", poly([(6.4, 12.2), (12.9, 19.4), (14.4, 8.9), (19.5, 18.2), (22.5, 7.4), (25.5, 18.2), (30.6, 8.9), (32.1, 19.4), (38.6, 12.2),
                   (33.6, 25.4), (32.0, 28.2), (13.0, 28.2), (11.4, 25.4)])),
    ("trim", circle(5.9, 11.0, 2.1)), ("trim", circle(14.0, 7.6, 2.1)), ("trim", circle(MID, 5.9, 2.3)),
    ("trim", circle(31.0, 7.6, 2.1)), ("trim", circle(39.1, 11.0, 2.1)),
    ("trim", bar(9.8, 26.8, 29.5)),
] + foot(13.6)
KING = [
    ("body", curve([(6.4, 27.0), (6.4, 27.0), (7.6, 32.0), (10.4, 36.4), (10.4, 36.4)])),
    ("body", curve([(0, 14.4), (0, 14.4), (4.6, 11.6), (10.2, 11.8), (13.4, 16.4), (12.2, 22.4), (9.4, 28.0), (9.4, 28.0)])),
    ("trim", poly([(20.9, 2.4), (24.1, 2.4), (24.1, 5.2), (27.2, 5.2), (27.2, 8.3), (24.1, 8.3), (24.1, 14.6), (20.9, 14.6), (20.9, 8.3), (17.8, 8.3), (17.8, 5.2), (20.9, 5.2)])),
    ("line", "M22.50 15.60L22.50 26.20"),
    ("line", "M31.60 16.20C32.60 19.60 31.00 22.80 28.90 25.40"),
    ("line", "M13.40 16.20C12.40 19.60 14.00 22.80 16.10 25.40"),
    ("trim", bar(9.8, 26.8, 29.5)),
] + foot(13.6)
KNIGHT = [
    ("body", curve([(11.2, 37.2), (11.2, 37.2), (12.6, 32.6), (17.6, 28.2), (20.6, 23.6), (20.6, 23.6), (17.2, 24.2), (14.0, 25.4),
                    (12.4, 27.4), (9.6, 27.9), (7.2, 25.8), (6.9, 22.8), (9.4, 19.2), (11.8, 14.6), (15.2, 10.6), (15.2, 10.6),
                    (15.0, 4.4), (15.0, 4.4), (18.4, 6.2), (20.6, 8.6), (20.6, 8.6), (27.6, 9.4), (33.2, 14.4), (35.4, 22.4), (34.8, 30.4), (33.4, 37.2), (33.4, 37.2)], mirrored=False)),
    ("trim", curve([(20.6, 6.6), (20.6, 6.6), (28.6, 7.0), (35.2, 12.6), (37.8, 21.4), (36.8, 31.6), (36.8, 31.6), (34.4, 29.4), (34.4, 29.4), (34.2, 25.4), (34.2, 25.4), (31.9, 22.8), (31.9, 22.8), (31.8, 18.8), (31.8, 18.8), (28.7, 16.4), (28.7, 16.4), (27.4, 12.6), (27.4, 12.6), (24.0, 11.6), (20.9, 9.6), (20.9, 9.6)], mirrored=False)),
    ("eye", circle(16.7, 15.6, 1.35)),
    ("eye", circle(10.0, 23.4, .85)),
    ("line", "M22.60 17.60C23.80 20.40 23.00 23.00 20.60 23.60"),
] + foot(13.0)

PIECES = [("pawn", PAWN), ("knight", KNIGHT), ("bishop", BISHOP), ("rook", ROOK), ("queen", QUEEN), ("king", KING)]


def svg(path):
    looks = {
        "white": dict(a="#FFFDF6", b="#EADFC8", c="#C3B08C", out="#3A2E22", t1="#F6D884", t2="#B98324", line="#8A7452", eye="#3A2E22"),
        "black": dict(a="#6A6872", b="#3A393F", c="#1F1E22", out="#0E0D10", t1="#F3CC6C", t2="#A8721B", line="#85838E", eye="#F3CC6C"),
    }
    s, side = [], 90
    s.append(f'<svg xmlns="http://www.w3.org/2000/svg" width="{side*8}" height="{side*4+140}"><defs>')
    for c, l in looks.items():
        s.append(f'<linearGradient id="{c}b" gradientUnits="userSpaceOnUse" x1="10" y1="8" x2="36" y2="38"><stop offset="0" stop-color="{l["a"]}"/><stop offset=".5" stop-color="{l["b"]}"/><stop offset="1" stop-color="{l["c"]}"/></linearGradient>')
        s.append(f'<linearGradient id="{c}t" gradientUnits="userSpaceOnUse" x1="10" y1="8" x2="36" y2="38"><stop offset="0" stop-color="{l["t1"]}"/><stop offset="1" stop-color="{l["t2"]}"/></linearGradient>')
    s.append("</defs>")
    def draw(c, layers, x, y, size):
        l = looks[c]
        s.append(f'<g transform="translate({x} {y}) scale({size/45})" stroke-linejoin="round" stroke-linecap="round">')
        for role, d in layers:
            if role in ("body", "trim"):
                s.append(f'<path d="{d}" transform="translate(0 .9)" fill="#000" stroke="#000" stroke-width="2.6" opacity=".10"/>')
        for role, d in layers:
            if role in ("body", "trim"):
                s.append(f'<path d="{d}" fill="{l["out"]}" stroke="{l["out"]}" stroke-width="2.5"/>')
        for role, d in layers:
            if role == "body": s.append(f'<path d="{d}" fill="url(#{c}b)"/>')
            if role == "trim": s.append(f'<path d="{d}" fill="url(#{c}t)" stroke="{l["out"]}" stroke-width=".9"/>')
            if role == "line": s.append(f'<path d="{d}" fill="none" stroke="{l["line"]}" stroke-width="1.2"/>')
            if role == "dent": s.append(f'<path d="{d}" fill="none" stroke="{l["out"]}" stroke-width="3.4"/><path d="{d}" fill="none" stroke="url(#{c}t)" stroke-width="1.6"/>')
            if role == "eye": s.append(f'<path d="{d}" fill="{l["eye"]}"/>')
        s.append("</g>")
    d = dict(PIECES)
    back = ["rook", "knight", "bishop", "queen", "king", "bishop", "knight", "rook"]
    for r in range(4):
        for f in range(8):
            s.append(f'<rect x="{f*side}" y="{r*side}" width="{side}" height="{side}" fill="{"#DDD0B4" if (r+f)%2==0 else "#527A62"}"/>')
            k = back[f] if r in (0, 3) else "pawn"
            draw("black" if r < 2 else "white", d[k], f*side + side*.04, r*side + side*.04, side*.92)
    for i, (k, layers) in enumerate(PIECES):
        s.append(f'<rect x="{i*120}" y="{side*4}" width="120" height="140" fill="#9db09a"/>')
        draw("white" if i % 2 else "black", layers, i*120, side*4 + 10, 120)
    open(path, "w").write("".join(s) + "</svg>")


def swift(path):
    role = {"body": "body", "trim": "trim", "line": "line", "dent": "dent", "eye": "eye"}
    o = ["import ChessCore", "", "/// The flat pieces on a grid of 45 by 45, drawn by ci/pieces/flat.py. Change them there.", "enum FlatPieceShapes {",
         "    enum Role { case body, trim, line, dent, eye }", "", "    static func layers(_ kind: PieceKind) -> [(role: Role, path: String)] {", "        switch kind {"]
    for k, layers in PIECES:
        o.append(f"        case .{k}: {k}")
    o += ["        }", "    }"]
    for k, layers in PIECES:
        o += ["", f"    private static let {k}: [(role: Role, path: String)] = ["] + [f'        (.{role[r]}, "{d}"),' for r, d in layers] + ["    ]"]
    open(path, "w").write("\n".join(o) + "\n}\n")


if __name__ == "__main__":
    a = next((x[6:] for x in sys.argv if x.startswith("--svg=")), None)
    if a:
        svg(a)
    else:
        swift(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../App/Sources/Features/Match/FlatPieceShapes.swift"))
