#!/usr/bin/env python3
"""Draws the six flat pieces and writes App/Sources/Features/Match/FlatPieceShapes.swift (or an SVG sheet: --svg=FILE).

A piece is a list of layers on a grid of 45 by 45: body and trim are filled shapes in one common outline,
shade is the dark side of the body before it, line and eye are drawn in the outline's colour.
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


def outline(points, mirrored=True):
    return curve(points, mirrored=mirrored)


def flip(points):
    return [(2*MID - x, y) for x, y in points]


def foot(half=12.9, neck=8.6):
    """A broad foot with a thin gold band on it."""
    return [
        ("body", outline([(0, 34.5), (half - 5, 34.8), (half - 1.5, 35.7), (half - .2, 38), (half, 41), (half, 41)])),
        ("shade", outline([(MID + half - 4.6, 34), (MID + half - 4.6, 34), (MID + half - 3, 37), (MID + half - 2.8, 42), (MID + half - 2.8, 42), (MID + half + 2, 42), (MID + half + 2, 42), (MID + half + 2, 34), (MID + half + 2, 34)], False)),
        ("trim", bar(neck, 32.7, 34.9, .9)),
    ]


PAWN = [
    ("body", outline([(3.0, 20), (3.0, 20), (4.0, 25.4), (8.2, 30.2), (10.9, 34.2), (11.6, 38), (11.6, 41), (11.6, 41)])),
    ("shade", outline([(21, 21), (21, 21), (23.8, 27), (28.6, 32.4), (30.8, 36.6), (31.1, 42), (31.1, 42), (36, 42), (36, 42), (36, 21), (36, 21)], False)),
    ("body", circle(MID, 13.9, 5.9)),
    ("shade", outline([(26.0, 7), (26.0, 7), (27.0, 13), (24.6, 17.2), (18.5, 19.6), (18.5, 19.6), (22, 23), (22, 23), (31, 22), (31, 22), (31, 7), (31, 7)], False)),
    ("trim", bar(6.5, 20.0, 22.7, 1.2)),
]
ROOK = [
    ("body", outline([(6.9, 18), (6.9, 18), (7.3, 25), (8.5, 34), (8.5, 34)])),
    ("shade", outline([(18, 20.6), (18, 20.6), (25.4, 22.2), (27.4, 27), (28.0, 34), (28.0, 34), (36, 34), (36, 34), (36, 18), (36, 18), (18, 18), (18, 18)], False)),
    ("body", poly([(12.3, 8.8), (17.0, 7.9), (17.6, 12.0), (19.9, 11.9), (19.9, 7.6), (25.1, 7.6), (25.1, 11.9), (27.4, 12.0), (28.0, 7.9), (32.7, 8.8),
                   (32.2, 15.2), (30.0, 19.0), (15.0, 19.0), (12.8, 15.2)])),
    ("shade", outline([(30.2, 7), (30.2, 7), (29.8, 13.6), (26.6, 20), (26.6, 20), (35, 20), (35, 20), (35, 7), (35, 7)], False)),
    ("line", "M14.40 19.20L30.60 19.20"),
] + foot(neck=9.4)
CUT = [(25.3, 9.5), (25.3, 9.5), (22.6, 14.2), (21.5, 20.8), (21.5, 20.8), (25.9, 21.6), (25.9, 21.6), (26.6, 17.0), (29.2, 12.9), (29.2, 12.9)]
BISHOP = [
    ("body", outline([(22.5, 7.0), (22.5, 7.0)] + CUT + [(32.0, 18.0), (32.6, 24.0), (30.2, 30.2), (27.2, 34), (27.2, 34), (17.8, 34), (17.8, 34),
                                                         (14.8, 30.2), (12.4, 24.0), (13.4, 17.4), (17.6, 11.4)], False)),
    ("shade", outline([(30.0, 12), (30.0, 12), (30.2, 20), (28.4, 27), (22.6, 34), (22.6, 34), (36, 34), (36, 34), (36, 12), (36, 12)], False)),
    ("body", circle(MID, 6.0, 2.7)),
] + foot()
TIPS = [(6.6, 12.6, 2.3), (14.0, 8.0, 2.4), (22.5, 6.3, 2.5), (31.0, 8.0, 2.4), (38.4, 12.6, 2.3)]
QUEEN = [
    ("body", poly([(6.6, 13.4), (13.7, 21.2), (14.0, 9.0), (18.7, 20.0), (22.5, 7.4), (26.3, 20.0), (31.0, 9.0), (31.3, 21.2), (38.4, 13.4),
                   (33.8, 25.6), (31.6, 34.0), (13.4, 34.0), (11.2, 25.6)])),
    ("shade", outline([(38.6, 13), (38.6, 13), (33.0, 22.4), (28.4, 28.6), (20.6, 34), (20.6, 34), (40, 34), (40, 34), (40, 13), (40, 13)], False)),
] + [("body", circle(*t)) for t in TIPS] + foot(neck=9.8)
EYE = [(26.0, 26.9), (26.0, 26.9), (30.2, 24.4), (32.9, 20.6), (31.2, 17.4), (27.8, 17.2), (26.0, 19.2), (26.0, 19.2)]
KING = [
    ("body", poly([(20.7, 3.4), (24.3, 3.4), (24.3, 6.3), (27.4, 6.3), (27.4, 9.7), (24.3, 9.7), (24.7, 16), (20.3, 16), (20.7, 9.7), (17.6, 9.7), (17.6, 6.3), (20.7, 6.3)])),
    ("body", outline([(0, 15.6), (0, 15.6), (3.6, 13.0), (9.4, 11.9), (14.2, 14.6), (15.2, 20.4), (12.4, 26.2), (9.0, 30.4), (8.2, 34), (8.2, 34)])
     + outline(EYE, False) + outline(flip(EYE)[::-1], False)),
    ("shade", outline([(34.2, 13), (34.2, 13), (35.4, 19.4), (32.4, 25.0), (27.6, 29.4), (25.2, 34), (25.2, 34), (40, 34), (40, 34), (40, 13), (40, 13)], False)),
] + foot(neck=9.4)
KNIGHT = [
    ("body", outline([(14.2, 34), (14.2, 34), (15.8, 29.8), (20.2, 25.8), (22.4, 22.2), (22.2, 18.8), (22.2, 18.8), (19.8, 21.8), (16.0, 22.8), (13.6, 25.6), (13.6, 25.6),
                      (10.4, 26.2), (7.0, 23.6), (7.0, 20.8), (10.8, 15.8), (12.6, 11.2), (16.0, 8.0), (16.0, 8.0),
                      (17.4, 3.8), (17.4, 3.8), (21.4, 7.2), (21.4, 7.2), (28.4, 8.8), (33.4, 14.0), (35.0, 21.6), (33.6, 28.6), (31.8, 34), (31.8, 34)], False)),
    ("shade", outline([(27.0, 7), (27.0, 7), (29.2, 12.4), (28.4, 15.0), (28.4, 15.0), (31.0, 17.2), (30.6, 21.0), (30.6, 21.0), (31.0, 24.4), (28.4, 27.0), (28.4, 27.0), (27.6, 31.0), (25.4, 34), (25.4, 34), (40, 34), (40, 34), (40, 7), (40, 7)], False)),
    ("eye", outline([(14.6, 15.0), (14.6, 15.0), (15.9, 12.9), (18.0, 13.2), (18.0, 13.2), (17.4, 15.0)], False)),
    ("eye", circle(9.8, 22.2, .7)),
] + foot()

PIECES = [("pawn", PAWN), ("knight", KNIGHT), ("bishop", BISHOP), ("rook", ROOK), ("queen", QUEEN), ("king", KING)]


def svg(path):
    looks = {
        "white": dict(body="#FCFAF4", shade="#D6CEBF", out="#453E36", trim="#E2B23F"),
        "black": dict(body="#56535A", shade="#3F3D43", out="#211F24", trim="#E2B23F"),
    }
    s, side = [], 90
    s.append(f'<svg xmlns="http://www.w3.org/2000/svg" width="{side*8}" height="{side*4+140}"><defs>')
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
        before = ""
        for i, (role, d) in enumerate(layers):
            if role == "body":
                before = d
                s.append(f'<path d="{d}" fill="{l["body"]}"/>')
            if role == "shade":
                name = f"c{len(s)}"
                s.append(f'<clipPath id="{name}"><path d="{before}"/></clipPath><path d="{d}" clip-path="url(#{name})" fill="{l["shade"]}"/>')
            if role == "trim": s.append(f'<path d="{d}" fill="{l["trim"]}" stroke="{l["out"]}" stroke-width="1"/>')
            if role == "line": s.append(f'<path d="{d}" fill="none" stroke="{l["out"]}" stroke-width="1.3"/>')
            if role == "eye": s.append(f'<path d="{d}" fill="{l["out"]}"/>')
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
    o = ["import ChessCore", "", "/// The flat pieces on a grid of 45 by 45, drawn by ci/pieces/flat.py. Change them there.", "enum FlatPieceShapes {",
         "    enum Role { case body, shade, trim, line, eye }", "", "    static func layers(_ kind: PieceKind) -> [(role: Role, path: String)] {", "        switch kind {"]
    for k, layers in PIECES:
        o.append(f"        case .{k}: {k}")
    o += ["        }", "    }"]
    for k, layers in PIECES:
        o += ["", f"    private static let {k}: [(role: Role, path: String)] = ["] + [f'        (.{r}, "{d}"),' for r, d in layers] + ["    ]"]
    open(path, "w").write("\n".join(o) + "\n}\n")


if __name__ == "__main__":
    a = next((x[6:] for x in sys.argv if x.startswith("--svg=")), None)
    if a:
        svg(a)
    else:
        swift(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../App/Sources/Features/Match/FlatPieceShapes.swift"))
