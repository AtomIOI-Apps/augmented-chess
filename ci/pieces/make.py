#!/usr/bin/env python3
"""Builds App/Resources/Pieces/*.usdz.  pip install numpy trimesh scikit-image fast-simplification embreex usd-core

Texture coordinates carry no picture. Across: 0.02 to 0.48 is the body and 0.52 to 0.98 the metal, each from a deep
fold to a point open to the sky (baked here). The app turns that into colour, shine and metal with one tiny texture.
"""
import json
import os
import sys
import numpy as np
import trimesh
from pxr import Usd, UsdGeom, Sdf, Gf, Vt, UsdUtils

import shapes

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../App/Resources/Pieces")


def rays(n):
    i = np.arange(n) + .5
    phi, t = np.arccos(1 - i / n), np.pi * (1 + 5**.5) * i   # one half sphere, even
    return np.stack([np.cos(t)*np.sin(phi), np.sin(t)*np.sin(phi), np.cos(phi)], 1)


def openness(points, normals, scene, count=160):
    local = rays(count)
    up = np.where(np.abs(normals[:, 1:2]) < .9, [[0, 1, 0]], [[1, 0, 0]])
    a = np.cross(up, normals)
    a /= np.maximum(np.linalg.norm(a, axis=1, keepdims=True), 1e-9)
    b = np.cross(normals, a)
    seen, weight = np.zeros(len(points)), 0
    for d in local:
        w = d[2]
        way = a*d[0] + b*d[1] + normals*d[2]
        # The square the piece stands on closes the lower half, softly.
        ground = np.where(way[:, 1] < 0, .35, 1.0)
        hit = scene.intersects_any(points + normals * 2e-3, way)
        seen += w * np.where(hit, 0, ground)
        weight += w
    return seen / weight


def settle(mesh, ao, others):
    """Points inside another part are never seen, but the triangles that lead to them are: such a point takes the
    value of its nearest seen neighbours, so a joint has no dark teeth. Then all values are evened out a little."""
    n = len(ao)
    hidden = np.zeros(n, bool)
    for other in others:
        near = np.all((mesh.vertices > other.bounds[0]) & (mesh.vertices < other.bounds[1]), axis=1)
        if near.any():
            hidden[np.flatnonzero(near)[other.contains(mesh.vertices[near])]] = True
    # Copies of one point on both sides of a crease count as neighbours.
    _, same = np.unique(mesh.vertices.round(5), axis=0, return_inverse=True)
    same = same.ravel()
    m = same.max() + 1
    edges = same[np.concatenate([mesh.faces[:, [0, 1]], mesh.faces[:, [1, 2]], mesh.faces[:, [2, 0]]])]
    edges = np.concatenate([edges, edges[:, ::-1]])
    seen = np.zeros(m, bool); value = np.zeros(m); count = np.bincount(same[~hidden], minlength=m)
    value = np.bincount(same, weights=np.where(hidden, 0, ao), minlength=m) / np.maximum(count, 1)
    seen = count > 0
    for _ in range(60):
        if seen.all():
            break
        from_seen = edges[seen[edges[:, 0]]]
        c = np.bincount(from_seen[:, 1], minlength=m)
        v = np.bincount(from_seen[:, 1], weights=value[from_seen[:, 0]], minlength=m) / np.maximum(c, 1)
        new = ~seen & (c > 0)
        value[new], seen[new] = v[new], True
    for _ in range(3):
        c = np.bincount(edges[:, 1], minlength=m)
        value = .5 * value + .5 * np.bincount(edges[:, 1], weights=value[edges[:, 0]], minlength=m) / np.maximum(c, 1)
    return value[same]


def assemble(kind):
    parts = shapes.build(kind)
    whole = trimesh.util.concatenate([m for m, _ in parts])
    scene = trimesh.ray.ray_pyembree.RayMeshIntersector(whole)
    P, N, UV, F, base = [], [], [], [], 0
    for i, (m, zone) in enumerate(parts):
        # Creases stay sharp: a corner takes only the faces that lie within 40 degrees of its own.
        s = trimesh.graph.smooth_shade(m, angle=np.radians(40))
        v, n = np.asarray(s.vertices), np.asarray(s.vertex_normals)
        ao = settle(s, openness(v, n, scene), [o for j, (o, _) in enumerate(parts) if j != i])
        P.append(v); N.append(n); F.append(np.asarray(s.faces) + base)
        UV.append(np.stack([np.clip(ao, 0, 1) * .46 + (.52 if zone else .02), np.full(len(v), .5)], 1))
        base += len(v)
    return [np.concatenate(x) for x in (P, N, UV, F)]




def write(kind, P, N, UV, F):
    name = kind.capitalize()
    tmp = f"/tmp/{kind}.usdc"
    if os.path.exists(tmp):
        os.remove(tmp)
    stage = Usd.Stage.CreateNew(tmp)
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1.0)
    root = UsdGeom.Xform.Define(stage, f"/{name}")
    stage.SetDefaultPrim(root.GetPrim())
    UsdGeom.Xform.Define(stage, f"/{name}/{kind}")
    mesh = UsdGeom.Mesh.Define(stage, f"/{name}/{kind}/{kind}")
    mesh.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(P.astype(np.float32)))
    mesh.CreateFaceVertexCountsAttr(Vt.IntArray([3] * len(F)))
    mesh.CreateFaceVertexIndicesAttr(Vt.IntArray(F.flatten().tolist()))
    mesh.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(N.astype(np.float32)))
    mesh.SetNormalsInterpolation(UsdGeom.Tokens.vertex)
    mesh.CreateSubdivisionSchemeAttr(UsdGeom.Tokens.none)
    mesh.CreateExtentAttr(Vt.Vec3fArray([Gf.Vec3f(*map(float, P.min(0))), Gf.Vec3f(*map(float, P.max(0)))]))
    st = UsdGeom.PrimvarsAPI(mesh).CreatePrimvar("st", Sdf.ValueTypeNames.TexCoord2fArray, UsdGeom.Tokens.vertex)
    st.Set(Vt.Vec2fArray.FromNumpy(UV.astype(np.float32)))
    stage.GetRootLayer().Save()
    os.makedirs(OUT, exist_ok=True)
    UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(tmp), os.path.join(OUT, f"{kind}.usdz"))


if __name__ == "__main__":
    kinds = [a for a in sys.argv[1:] if a in shapes.PIECES] or list(shapes.PIECES)
    preview = next((a[10:] for a in sys.argv if a.startswith("--preview=")), None)
    for kind in kinds:
        P, N, UV, F = assemble(kind)
        print(kind, len(P), "points", len(F), "triangles", "size", P.min(0).round(3), P.max(0).round(3))
        if preview:
            json.dump(dict(p=P.round(5).flatten().tolist(), n=N.round(4).flatten().tolist(),
                           uv=UV.round(4).flatten().tolist(), f=F.flatten().tolist()), open(f"{preview}/{kind}.json", "w"))
        else:
            write(kind, P, N, UV, F)
