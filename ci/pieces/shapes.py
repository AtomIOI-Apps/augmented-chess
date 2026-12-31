"""The six 3D pieces, modelled from scratch. Units: a piece of full height is 1; +Y up, +Z ahead.

Every part is a closed surface with a zone: 0 is the body, 1 the metal trim.
"""
import numpy as np
import trimesh
from skimage import measure

BODY, TRIM = 0, 1


def smooth(points, n=8):
    """Catmull-Rom through (radius, height) points; a point given twice stays a sharp corner."""
    p = np.array(points, float)
    out = [p[0]]
    for i in range(len(p) - 1):
        a, b = p[i], p[i + 1]
        if np.allclose(a, b):
            continue
        before = p[i - 1] if i > 0 else a
        after = p[i + 2] if i + 2 < len(p) else b
        sharp_a, sharp_b = np.allclose(before, a), np.allclose(after, b)
        ma = (b - a) if sharp_a else (b - before) / 2
        mb = (b - a) if sharp_b else (after - a) / 2
        for t in np.linspace(0, 1, n + 1)[1:]:
            h = (2*t**3 - 3*t**2 + 1)*a + (t**3 - 2*t**2 + t)*ma + (-2*t**3 + 3*t**2)*b + (t**3 - t**2)*mb
            out.append([max(h[0], 0), h[1]])
    return np.array(out)


def lathe(points, sides=44, n=4, shape=None):
    """Turns a profile (bottom to top) round the Y axis. `shape(angle, r, y)` may move points."""
    prof = smooth(points, n)
    ang = np.linspace(0, 2 * np.pi, sides, endpoint=False)
    rings = []
    for r, y in prof:
        ring = np.stack([r * np.sin(ang), np.full(sides, y), r * np.cos(ang)], 1)
        if shape is not None:
            ring = np.array([shape(a, r, y) for a in ang])
        rings.append(ring)
    v = np.concatenate(rings + [[[0, prof[0][1], 0]], [[0, prof[-1][1], 0]]])
    f, m = [], len(prof)
    for i in range(m - 1):
        for j in range(sides):
            k = (j + 1) % sides
            a, b, c, d = i*sides + j, i*sides + k, (i+1)*sides + k, (i+1)*sides + j
            f += [[a, b, c], [a, c, d]]
    low, high = m * sides, m * sides + 1
    for j in range(sides):
        k = (j + 1) % sides
        f += [[low, k, j], [high, (m-1)*sides + j, (m-1)*sides + k]]
    mesh = trimesh.Trimesh(v, f, process=True)
    mesh.update_faces(mesh.nondegenerate_faces())
    mesh.remove_unreferenced_vertices()
    return mesh


def ball(at, r, detail=2):
    m = trimesh.creation.icosphere(subdivisions=detail, radius=1)
    m.apply_scale(r if np.ndim(r) else [r] * 3)
    m.apply_translation(at)
    return m


def field(f, low, high, step):
    """The surface where the distance field `f` is zero."""
    axes = [np.arange(a, b + step, step) for a, b in zip(low, high)]
    g = np.meshgrid(*axes, indexing="ij")
    d = f(*g)
    v, t, _, _ = measure.marching_cubes(d, 0, spacing=(step,) * 3)
    m = trimesh.Trimesh(v + np.array(low), t, process=True)
    if m.volume < 0:
        m.invert()
    return m


def lighter(mesh, faces):
    import fast_simplification
    if len(mesh.faces) <= faces:
        return mesh
    v, f = fast_simplification.simplify(np.asarray(mesh.vertices, np.float32), np.asarray(mesh.faces),
                                        target_reduction=1 - faces / len(mesh.faces), agg=3)
    return trimesh.Trimesh(v, f, process=True)


# Distance fields -------------------------------------------------------------------------------

def union(a, b, k=0.0):
    if k <= 0:
        return np.minimum(a, b)
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)


def cut(a, b, k=0.0):
    return -union(-a, b, k)


def cone(x, y, z, a, b, ra, rb):
    """A capsule from a to b whose radius goes from ra to rb."""
    a, b = np.array(a, float), np.array(b, float)
    d = b - a
    t = np.clip(((x-a[0])*d[0] + (y-a[1])*d[1] + (z-a[2])*d[2]) / d.dot(d), 0, 1)
    return np.sqrt((x-a[0]-t*d[0])**2 + (y-a[1]-t*d[1])**2 + (z-a[2]-t*d[2])**2) - (ra + (rb-ra)*t)


def egg(x, y, z, at, r):
    q = np.sqrt(((x-at[0])/r[0])**2 + ((y-at[1])/r[1])**2 + ((z-at[2])/r[2])**2)
    return (q - 1) * min(r)


def box(x, y, z, at, half, round_=0.0):
    q = [np.abs(c - m) - (h - round_) for c, m, h in zip((x, y, z), at, half)]
    outside = np.sqrt(sum(np.maximum(c, 0)**2 for c in q))
    return outside + np.minimum(np.maximum(np.maximum(q[0], q[1]), q[2]), 0) - round_


# Pieces ----------------------------------------------------------------------------------------

def foot(r, h=0.10, ringed=True):
    """The turned foot every piece stands on, with a thin metal ring in it. `r` is its widest radius."""
    body = lathe([(r*.94, 0), (r*.94, 0), (r, .018), (r, h*.42), (r*.93, h*.58), (r*.93, h*.58),
                  (r*.80, h*.80), (r*.68, h*.91), (r*.50, h*.94), (0, h*.94)])
    ring = lathe([(r*.70, h*.60), (r*.88, h*.60), (r*.905, h*.70), (r*.865, h*.80), (r*.70, h*.80)], n=3)
    return [(body, BODY), (ring, TRIM)] if ringed else [(body, BODY)]


def collar(y, r, thick=0.022, zone=TRIM):
    return lathe([(r*.6, y - thick), (r*.93, y - thick*.9), (r, y), (r*.93, y + thick*.9), (r*.6, y + thick)], n=4), zone


def pawn():
    r = .190
    return foot(r, .11, ringed=False) + [
        (lathe([(r*.69, .09), (r*.62, .15), (.085, .24), (.070, .33), (.075, .36), (0, .36)]), BODY),
        collar(.335, .134, .02),
        (ball([0, .445, 0], .122, 3), BODY),
    ]


def slab(size, at, turn=0.0, about=(0, 1, 0)):
    m = trimesh.creation.box(extents=size)
    m.apply_transform(trimesh.transformations.rotation_matrix(turn, about))
    m.apply_translation(at)
    return m


def rook():
    r = .215
    # An open turret: four strong battlements round a deep well, a ring with four gaps from above.
    turret = lathe([(.150, .430), (.186, .438), (.194, .452), (.196, .500), (.196, .500), (.204, .512), (.212, .528),
                    (.212, .528), (.214, .625), (.214, .625), (.208, .638), (.208, .638), (.140, .638), (.140, .638),
                    (.134, .630), (.134, .630), (.124, .462), (.124, .462), (0, .462)], sides=64, n=2)
    for t in (np.pi/4, 3*np.pi/4):
        turret = turret.difference(slab([.112, .15, .6], [0, .637, 0], t))
    return foot(r, .11) + [
        (lathe([(r*.70, .09), (.150, .17), (.128, .28), (.132, .37), (.160, .43), (.160, .44), (0, .445)]), BODY),
        collar(.412, .178, .018),
        (turret, BODY),
        (lathe([(.1235, .455), (.1235, .480), (.1235, .480), (.108, .486), (.092, .480), (.092, .480), (.092, .455)], n=2), TRIM),
    ]


def bishop():
    r = .200
    # A real mitre: flat front to back, pointed, with a slanting cleft that shows gold from above.
    profile = [(.060, .515), (.060, .515), (.116, .550), (.146, .625), (.134, .715), (.084, .800), (.030, .862), (0, .872)]

    def hat(a, rad, y, grow=1.0):
        k = np.clip((y - .52) / .10, 0, 1)
        return [grow * rad * np.sin(a) * (1 + .20*k), y, grow * rad * np.cos(a) * (1 - .14*k)]
    mitre = lathe(profile, shape=hat, n=5, sides=56)
    lining = lathe(profile, shape=lambda a, rad, y: hat(a, rad, y, .80), n=5, sides=56)
    lining = lining.intersection(slab([.10, .19, .4], [.062, .745, 0], -.62, (0, 0, 1)))
    mitre = mitre.difference(slab([.046, .24, .5], [.062, .775, 0], -.62, (0, 0, 1)))
    return foot(r, .11) + [
        (lathe([(r*.70, .09), (.125, .18), (.082, .30), (.066, .42), (.080, .50), (.085, .53), (0, .53)]), BODY),
        collar(.455, .108, .016, BODY), collar(.500, .134, .020),
        (mitre, BODY), (lining, TRIM),
        (ball([0, .872, 0], .042), TRIM),
    ]


def queen():
    r = .222
    points = 8
    def crown(a, rad, y):
        # The rim opens into eight petals.
        k = np.clip((y - .70) / .16, 0, 1)
        wave = np.cos(a * points)
        rr = rad * (1 + .10 * k * wave)
        return [rr * np.sin(a), y + .034 * k * k * wave * (rad > .10), rr * np.cos(a)]
    cup = lathe([(.082, .625), (.100, .67), (.135, .76), (.186, .850), (.186, .850), (.166, .852), (.166, .852),
                 (.120, .79), (.06, .765), (0, .762)], shape=crown, sides=80, n=3)
    pearls = [(ball([.196*np.sin(t), .888, .196*np.cos(t)], .030, 2), TRIM)
              for t in np.arange(points) * 2 * np.pi / points]
    return foot(r, .12) + [
        (lathe([(r*.70, .10), (.140, .20), (.092, .34), (.073, .50), (.080, .60), (.090, .64), (0, .64)]), BODY),
        collar(.560, .118, .018, BODY), collar(.610, .138, .022),
        (cup, BODY),
        (lathe([(.105, .775), (.098, .83), (.060, .875), (.024, .892), (0, .895)]), BODY),
        (ball([0, .912, 0], .043), TRIM),
    ] + pearls


def king():
    r = .222
    # A closed crown with a cross that has arms to all four sides, so it is a cross from above too.
    def cross(x, y, z):
        d = box(x, y, z, [0, .900, 0], [.026, .100, .026], .010)
        for px, pz in ((x, z), (z, x)):
            t = np.clip(np.abs(px) / .098, 0, 1)
            arm = box(px, y, pz, [0, .925, 0], [.100, .028, .027], .008) - .010 * t
            d = np.minimum(d, arm)
        return d
    c = lighter(field(cross, (-.13, .78, -.13), (.13, 1.02, .13), .0065), 1300)
    c.vertices[:, 1] *= 1.0 / c.vertices[:, 1].max()
    return foot(r, .12) + [
        (lathe([(r*.70, .10), (.148, .20), (.104, .34), (.088, .46), (.096, .54), (.105, .58), (0, .58)]), BODY),
        collar(.500, .130, .018, BODY), collar(.550, .150, .022),
        (lathe([(.100, .57), (.112, .60), (.150, .70), (.172, .755), (.172, .755), (.172, .755), (0, .756)]), BODY),
        (lathe([(.12, .738), (.176, .740), (.186, .757), (.176, .775), (.12, .777)], n=4), TRIM),
        (lathe([(.150, .765), (.140, .800), (.095, .838), (.03, .855), (0, .856)]), BODY),
        (c, TRIM),
    ]


def knight():
    r = .215
    # The head reaches ahead (+Z) with ears up; the neck arches back and the mane runs over it.
    def horse(x, y, z):
        ax = np.abs(x)
        neck = cone(x*1.12, y, z, [0, .12, -.02], [0, .33, -.075], .150, .120)
        neck = union(neck, cone(x*1.18, y, z, [0, .33, -.075], [0, .57, -.055], .120, .104), .05)
        neck = union(neck, cone(x*1.05, y, z, [0, .15, .05], [0, .30, .02], .115, .085), .06)
        skull = cone(x, y, z, [0, .615, -.005], [0, .570, .115], .102, .086)
        nose = cone(x*1.04, y, z, [0, .570, .115], [0, .490, .262], .078, .060)
        d = union(neck, skull, .045)
        d = union(d, nose, .030)
        d = union(d, egg(ax, y, z, [.048, .545, .045], [.056, .080, .080]), .02)      # cheeks
        d = union(d, egg(ax, y, z, [.034, .487, .280], [.034, .036, .036]), .016)     # nostrils
        d = union(d, egg(ax, y, z, [.070, .622, .078], [.026, .022, .036]), .014)     # brows
        ear = cone(ax, y, z, [.056, .665, -.030], [.080, .775, -.020], .038, .008)
        d = union(d, ear, .014)
        d = cut(d, egg(ax, y, z, [.090, .728, .006], [.018, .046, .024]), .008)       # inside of the ears
        d = cut(d, egg(ax, y, z, [.097, .600, .094], [.020, .016, .024]), .006)       # eyes
        d = cut(d, egg(ax, y, z, [.054, .492, .306], [.013, .012, .015]), .005)       # nose holes
        d = cut(d, cone(ax, y, z, [.074, .466, .235], [.080, .500, .175], .009, .005), .005)  # mouth
        d = cut(d, egg(x, y, z, [0, .375, .195], [.2, .080, .095]), .04)               # throat
        return np.maximum(d, .072 - y)

    def mane(x, y, z):
        # One swept crest from the brow down the back of the neck, with shallow waves.
        path = [(.655, .070), (.708, .030), (.722, -.040), (.690, -.112), (.625, -.158), (.540, -.182), (.440, -.196), (.330, -.205), (.235, -.196)]
        wide = [.020, .032, .040, .044, .046, .044, .040, .034, .018]
        d = np.full_like(x, 9.0)
        for i in range(len(path) - 1):
            d = np.minimum(d, cone(x, y, z, [0, *path[i]], [0, *path[i+1]], wide[i], wide[i+1]))
        along = np.arctan2(y - .45, -(z - .02))
        return d - .0045 * np.sin(along * 17)
    head = lighter(field(horse, (-.21, .055, -.26), (.21, .82, .36), .0085), 5600)
    crest = lighter(field(mane, (-.08, .14, -.28), (.08, .80, .14), .0085), 1600)
    for m in (head, crest):
        trimesh.smoothing.filter_taubin(m, iterations=6)
    return foot(r, .12) + [(head, BODY), (crest, TRIM)]


PIECES = dict(pawn=(pawn, .565), rook=(rook, .638), knight=(knight, .787), bishop=(bishop, .9035),
              queen=(queen, .955), king=(king, 1.0))


def build(kind):
    make, height = PIECES[kind]
    parts = make()
    top = max(m.vertices[:, 1].max() for m, _ in parts)
    for m, _ in parts:
        m.vertices[:, 1] *= height / top
        m.fix_normals()
    return parts
