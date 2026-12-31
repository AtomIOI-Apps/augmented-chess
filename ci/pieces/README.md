# Pieces and boards

All shapes and pictures are made here, from scratch; nothing is taken from another set.

- `python3 make.py` models the 3D pieces (`shapes.py`) and writes `App/Resources/Pieces/*.usdz`.
- `python3 boards.py` draws the marble and wood of the three boards into the asset catalogue.
- `python3 flat.py` writes the flat pieces to `FlatPieceShapes.swift`; `--svg=sheet.svg` draws them for a look.

Needs `pip install numpy scipy pillow trimesh scikit-image fast-simplification manifold3d embreex usd-core`.
