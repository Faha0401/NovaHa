"""Procedurally builds the NovaHa custom low-poly assets and exports source GLBs.

Assets (authored in metres, origin at ground centre, Blender Z up):
  skyscraper_A, skyscraper_B, commercial_building, commercial_modern,
  office_glass, hotel, warehouse, basketball_court, parking_lot. All
  commercial buildings (towers, shop, modern shop, glass office, hotel, warehouse) stand on the road-base grey
  plinth ("road_base", sampled from the kit road/base texture).

Run headless:
  blender.exe --background --python tools/blender_make_assets.py [-- name ...]

Outputs: assets/models/environment/created/<name>.glb
Then fracture them with tools/blender_fracture_created.py.
"""
import math
import os
import random
import sys

import bmesh
import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, "assets", "models", "environment", "created")

# name -> (linear RGB, roughness)
MATERIALS = {
    "grass": ((0.32, 0.55, 0.22), 0.95),
    "grass_dark": ((0.24, 0.43, 0.17), 0.95),
    "stone": ((0.65, 0.65, 0.63), 0.92),
    "stone_light": ((0.76, 0.76, 0.74), 0.92),
    "stone_dark": ((0.45, 0.45, 0.43), 0.92),
    "concrete": ((0.68, 0.66, 0.62), 0.92),
    "concrete_dark": ((0.52, 0.51, 0.48), 0.92),
    "water": ((0.30, 0.58, 0.80), 0.12),
    "white": ((0.92, 0.92, 0.90), 0.85),
    "cream": ((0.88, 0.85, 0.77), 0.88),
    "dark": ((0.15, 0.17, 0.20), 0.80),
    "glass": ((0.23, 0.40, 0.58), 0.22),
    "glass_light": ((0.42, 0.63, 0.80), 0.22),
    "blue": ((0.16, 0.30, 0.64), 0.85),
    "red": ((0.66, 0.18, 0.15), 0.88),
    "orange": ((0.90, 0.48, 0.16), 0.80),
    "yellow": ((0.96, 0.82, 0.26), 0.80),
    "pink": ((0.94, 0.55, 0.71), 0.80),
    "purple": ((0.64, 0.40, 0.74), 0.80),
    "leaf": ((0.30, 0.56, 0.25), 0.90),
    "stem": ((0.24, 0.44, 0.20), 0.90),
    "soil": ((0.36, 0.28, 0.20), 0.95),
    "wood": ((0.60, 0.50, 0.38), 0.88),
    "fence": ((0.87, 0.87, 0.84), 0.90),
    "metal": ((0.20, 0.22, 0.25), 0.70),
    "rim": ((0.86, 0.42, 0.13), 0.60),
    "apron": ((0.20, 0.25, 0.34), 0.90),
    "shutters": ((0.18, 0.26, 0.40), 0.85),
    "lit_glass": ((0.55, 0.74, 0.86), 0.25),
    "flower_white": ((0.97, 0.95, 0.90), 0.80),
    "flower_orange": ((0.97, 0.60, 0.20), 0.80),
    # road-base grey (sampled from the kit base/road kerb texture, linear RGB)
    "road_base": ((0.216, 0.246, 0.280), 0.92),
    # commercial buildings (modern glass / brick hotel / industrial)
    "brick": ((0.50, 0.25, 0.17), 0.90),
    "brick_dark": ((0.38, 0.19, 0.13), 0.90),
    "panel": ((0.36, 0.38, 0.41), 0.85),
    "panel_light": ((0.60, 0.62, 0.65), 0.85),
    "glass_dark": ((0.08, 0.16, 0.24), 0.25),
    "glass_blue": ((0.14, 0.30, 0.44), 0.20),
    "metal_light": ((0.62, 0.65, 0.68), 0.65),
    "wood_light": ((0.70, 0.55, 0.36), 0.88),
    "roof_dark": ((0.24, 0.26, 0.29), 0.90),
    "gold": ((0.80, 0.62, 0.25), 0.55),
    "teal": ((0.13, 0.42, 0.44), 0.80),
    # parking lot tile
    "asphalt": ((0.095, 0.105, 0.125), 0.90),
    "paint_white": ((0.84, 0.84, 0.82), 0.80),
}

MADE_MATERIALS = {}


def material(name):
    if name in MADE_MATERIALS:
        return MADE_MATERIALS[name]
    color, rough = MATERIALS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = None
    for node in m.node_tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            bsdf = node
            break
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (color[0], color[1], color[2], 1.0)
        bsdf.inputs["Roughness"].default_value = rough
        bsdf.inputs["Metallic"].default_value = 0.0
    m.diffuse_color = (color[0], color[1], color[2], 1.0)
    MADE_MATERIALS[name] = m
    return m


class MeshBuilder:
    """Accumulates closed islands (boxes / cylinders / rings / arcs) with
    per-face materials in plain Python lists, then turns them into one mesh."""

    def __init__(self):
        self.verts = []
        self.faces = []  # (indices tuple, material name)

    def _v(self, x, y, z):
        self.verts.append((x, y, z))
        return len(self.verts) - 1

    def box(self, mat, cx, cy, cz, sx, sy, sz):
        x0, x1 = cx - sx * 0.5, cx + sx * 0.5
        y0, y1 = cy - sy * 0.5, cy + sy * 0.5
        z0, z1 = cz - sz * 0.5, cz + sz * 0.5
        i = [
            self._v(x0, y0, z0), self._v(x1, y0, z0),
            self._v(x1, y1, z0), self._v(x0, y1, z0),
            self._v(x0, y0, z1), self._v(x1, y0, z1),
            self._v(x1, y1, z1), self._v(x0, y1, z1),
        ]
        for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
                  (2, 3, 7, 6), (3, 0, 4, 7), (1, 2, 6, 5)):
            self.faces.append((tuple(i[k] for k in f), mat))

    def box_rot(self, mat, cx, cy, cz, sx, sy, sz, rot=0.0):
        """Box rotated `rot` radians about the vertical (Z) axis."""
        x0, x1 = cx - sx * 0.5, cx + sx * 0.5
        y0, y1 = cy - sy * 0.5, cy + sy * 0.5
        z0, z1 = cz - sz * 0.5, cz + sz * 0.5
        c, s = math.cos(rot), math.sin(rot)
        corners = []
        for (x, y) in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
            dx, dy = x - cx, y - cy
            corners.append((cx + dx * c - dy * s, cy + dx * s + dy * c))
        i = [self._v(px, py, z0) for (px, py) in corners]
        i += [self._v(px, py, z1) for (px, py) in corners]
        for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4),
                  (2, 3, 7, 6), (3, 0, 4, 7), (1, 2, 6, 5)):
            self.faces.append((tuple(i[k] for k in f), mat))

    def cyl(self, mat, cx, cy, z0, z1, r0, r1=None, segs=10, rot=0.0):
        if r1 is None:
            r1 = r0
        bot, top = [], []
        for k in range(segs):
            a = 2.0 * math.pi * k / segs + rot
            c, s = math.cos(a), math.sin(a)
            bot.append(self._v(cx + r0 * c, cy + r0 * s, z0))
            top.append(self._v(cx + r1 * c, cy + r1 * s, z1))
        cb = self._v(cx, cy, z0)
        ct = self._v(cx, cy, z1)
        for k in range(segs):
            k2 = (k + 1) % segs
            self.faces.append(((bot[k], bot[k2], top[k2], top[k]), mat))
            self.faces.append(((cb, bot[k2], bot[k]), mat))
            self.faces.append(((ct, top[k], top[k2]), mat))

    def ring(self, mat, cx, cy, z0, z1, r_in, r_out, segs=12):
        ib, it, ob, ot = [], [], [], []
        for k in range(segs):
            a = 2.0 * math.pi * k / segs
            c, s = math.cos(a), math.sin(a)
            ib.append(self._v(cx + r_in * c, cy + r_in * s, z0))
            it.append(self._v(cx + r_in * c, cy + r_in * s, z1))
            ob.append(self._v(cx + r_out * c, cy + r_out * s, z0))
            ot.append(self._v(cx + r_out * c, cy + r_out * s, z1))
        for k in range(segs):
            k2 = (k + 1) % segs
            self.faces.append(((it[k], ot[k], ot[k2], it[k2]), mat))
            self.faces.append(((ib[k], ib[k2], ob[k2], ob[k]), mat))
            self.faces.append(((ob[k], ob[k2], ot[k2], ot[k]), mat))
            self.faces.append(((ib[k], it[k], it[k2], ib[k2]), mat))

    def arc_ring(self, mat, cx, cy, z0, z1, r_in, r_out, a0_deg, a1_deg, segs=8):
        ang = [math.radians(a0_deg + (a1_deg - a0_deg) * k / segs)
               for k in range(segs + 1)]
        ib, it, ob, ot = [], [], [], []
        for a in ang:
            c, s = math.cos(a), math.sin(a)
            ib.append(self._v(cx + r_in * c, cy + r_in * s, z0))
            it.append(self._v(cx + r_in * c, cy + r_in * s, z1))
            ob.append(self._v(cx + r_out * c, cy + r_out * s, z0))
            ot.append(self._v(cx + r_out * c, cy + r_out * s, z1))
        for k in range(segs):
            self.faces.append(((it[k], ot[k], ot[k + 1], it[k + 1]), mat))
            self.faces.append(((ib[k], ib[k + 1], ob[k + 1], ob[k]), mat))
            self.faces.append(((ob[k], ob[k + 1], ot[k + 1], ot[k]), mat))
            self.faces.append(((ib[k], it[k], it[k + 1], ib[k + 1]), mat))
        self.faces.append(((ib[0], ob[0], ot[0], it[0]), mat))
        self.faces.append(((ib[-1], it[-1], ot[-1], ob[-1]), mat))

    def sphere(self, mat, cx, cy, cz, r):
        tmp = bmesh.new()
        bmesh.ops.create_icosphere(tmp, subdivisions=1, radius=r)
        tmp.verts.ensure_lookup_table()
        tmp.faces.ensure_lookup_table()
        vmap = {}
        for v in tmp.verts:
            vmap[v.index] = self._v(v.co.x + cx, v.co.y + cy, v.co.z + cz)
        for f in tmp.faces:
            self.faces.append((tuple(vmap[v.index] for v in f.verts), mat))
        tmp.free()

    def build(self, name):
        used = []
        remap = {}
        for _f, mat in self.faces:
            if mat not in remap:
                remap[mat] = len(used)
                used.append(mat)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(self.verts, [], [f for f, _m in self.faces])
        mesh.update()
        for mat in used:
            mesh.materials.append(material(mat))
        for poly, (_f, mat) in zip(mesh.polygons, self.faces):
            poly.material_index = remap[mat]
            poly.use_smooth = False
        bm = bmesh.new()
        bm.from_mesh(mesh)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        bm.to_mesh(mesh)
        bm.free()
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.scene.collection.objects.link(obj)
        return obj, used


# --------------------------------------------------------------------------- #
# Wall-facing helpers (front = -Y, back = +Y, sides = +-X)
# --------------------------------------------------------------------------- #

def _face_box(b, mat, axis, sign, plane, u, out, zc, w, thick, h):
    """Box attached to a wall: axis 'y' -> wall at y=plane (u = x);
    axis 'x' -> wall at x=plane (u = y). sign +-1 = outward, `out` = centre
    offset from the wall plane."""
    if axis == "y":
        b.box(mat, u, plane + sign * out, zc, w, thick, h)
    else:
        b.box(mat, plane + sign * out, u, zc, thick, w, h)


def wall_window(b, axis, sign, plane, u, zc, w, h, frame="white", glass="glass",
                shutters=None, mullion=True, horizontal=True):
    """Framed window: lintel, sill, jambs, glass, optional mullions/shutters."""
    out = 0.045
    _face_box(b, frame, axis, sign, plane, u, out, zc + h * 0.5 + 0.05, w + 0.26, 0.12, 0.10)
    _face_box(b, frame, axis, sign, plane, u, out + 0.015, zc - h * 0.5 - 0.05, w + 0.30, 0.16, 0.09)
    for s in (-1, 1):
        _face_box(b, frame, axis, sign, plane, u + s * (w * 0.5 + 0.045), out, zc, 0.09, 0.12, h + 0.12)
    _face_box(b, glass, axis, sign, plane, u, 0.015, zc, w, 0.05, h)
    if mullion:
        _face_box(b, frame, axis, sign, plane, u, out + 0.005, zc, 0.045, 0.045, h)
    if horizontal:
        _face_box(b, frame, axis, sign, plane, u, out + 0.005, zc + h * 0.15, w, 0.045, 0.045)
    if shutters:
        for s in (-1, 1):
            _face_box(b, shutters, axis, sign, plane, u + s * (w * 0.5 + 0.20), out - 0.015, zc, 0.15, 0.05, h + 0.04)


def wall_door(b, axis, sign, plane, u, z0, w=0.62, h=1.06, leaf="wood", frame="white", pane="lit_glass"):
    """Framed door with knob and optional lit pane; z0 = bottom of leaf."""
    out = 0.04
    _face_box(b, leaf, axis, sign, plane, u, out - 0.005, z0 + h * 0.5, w, 0.07, h)
    _face_box(b, frame, axis, sign, plane, u, out, z0 + h + 0.05, w + 0.22, 0.12, 0.10)
    for s in (-1, 1):
        _face_box(b, frame, axis, sign, plane, u + s * (w * 0.5 + 0.06), out, z0 + h * 0.5, 0.10, 0.12, h + 0.08)
    if pane:
        _face_box(b, pane, axis, sign, plane, u, out + 0.03, z0 + h * 0.55, w * 0.55, 0.03, h * 0.36)
    _face_box(b, "metal", axis, sign, plane, u + (w * 0.5 - 0.12), out + 0.05, z0 + h * 0.48, 0.06, 0.06, 0.10)


def wrap_band(b, mat, W, D, z, h=0.14, out=0.06):
    """Horizontal band wrapping all four walls (embedded 0.02)."""
    fy, sx = D * 0.5, W * 0.5
    b.box(mat, 0, -(fy + out * 0.5 - 0.01), z, W + out * 2, out + 0.02, h)
    b.box(mat, 0, (fy + out * 0.5 - 0.01), z, W + out * 2, out + 0.02, h)
    b.box(mat, (sx + out * 0.5 - 0.01), 0, z, out + 0.02, D - 0.02, h)
    b.box(mat, -(sx + out * 0.5 - 0.01), 0, z, out + 0.02, D - 0.02, h)


def _balcony(b, axis, sign, plane, u, zc, w=0.72, out=0.34):
    """Small balcony slab + metal rail (front side of a wall)."""
    slab_z = zc - 0.42
    _face_box(b, "white", axis, sign, plane, u, out * 0.5 - 0.02, slab_z, w, out + 0.04, 0.06)
    rail_z1 = slab_z + 0.34
    mid = slab_z + 0.18
    rh = 0.31
    _face_box(b, "metal", axis, sign, plane, u, out + 0.01, rail_z1, w, 0.04, 0.04)          # top rail
    _face_box(b, "metal", axis, sign, plane, u, out + 0.01, mid, w, 0.04, 0.04)             # mid rail
    for s in (-1, 1):
        cu = u + s * (w * 0.5 - 0.03)
        _face_box(b, "metal", axis, sign, plane, cu, out + 0.01, mid + 0.03, 0.04, 0.04, rh)  # front posts
        _face_box(b, "metal", axis, sign, plane, cu, out * 0.5, rail_z1, 0.04, out, 0.04)     # side top rails
        _face_box(b, "metal", axis, sign, plane, cu, out * 0.5, mid, 0.04, out, 0.04)         # side mid rails
        _face_box(b, "metal", axis, sign, plane, cu, 0.05, mid + 0.03, 0.04, 0.04, rh)        # wall posts


# --------------------------------------------------------------------------- #
# Assets
# --------------------------------------------------------------------------- #

# Old garden_* / fountain assets were retired (replaced by the Ultimate Nature
# pack and the Mini Cozy Park garden) and now live in tools/blender_convert_nature.py.


def asset_skyscraper_a(b):
    base = 0.1667
    floors = 14
    fh = 0.83
    height = floors * fh
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    # Glass core (single closed box) from base top to roof
    b.box("glass", 0, 0, base + height * 0.5, 2.20, 2.20, height)
    # White floor ledges: 4 bands around the core, touching its faces.
    for f in range(floors + 1):
        z = base + f * fh
        if f < floors:
            z += 0.50
        band = 0.14
        ledge_mat = "road_base" if f == 0 else "white"
        b.box(ledge_mat, 0, -1.21, z, 2.64, 0.22, band)
        b.box(ledge_mat, 0, 1.21, z, 2.64, 0.22, band)
        b.box(ledge_mat, -1.21, 0, z, 0.22, 2.20, band)
        b.box(ledge_mat, 1.21, 0, z, 0.22, 2.20, band)
    top = base + height
    b.box("concrete", 0, 0, top + 0.08, 2.50, 2.50, 0.16)
    b.box("concrete_dark", 0, 0, top + 0.16 + 0.25, 1.20, 1.20, 0.50)
    b.box("metal", 0, 0, top + 0.66 + 0.40, 0.06, 0.06, 0.80)


def asset_skyscraper_b(b):
    base = 0.1667
    floors = 10
    fh = 0.86
    height = floors * fh
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("glass_light", 0, 0, base + height * 0.5, 2.30, 2.30, height)
    # White balcony slabs wrapping the core every floor (touch the core faces).
    for f in range(floors + 1):
        z = base + f * fh
        t = 0.10
        slab_mat = "road_base" if f == 0 else "white"
        b.box(slab_mat, 0, -1.315, z, 2.95, 0.33, t)
        b.box(slab_mat, 0, 1.315, z, 2.95, 0.33, t)
        b.box(slab_mat, -1.315, 0, z, 0.33, 2.30, t)
        b.box(slab_mat, 1.315, 0, z, 0.33, 2.30, t)
    top = base + height
    b.box("white", 0, 0, top + 0.11, 2.00, 2.00, 0.22)
    b.box("blue", 0, 0, top + 0.22 + 0.275, 1.30, 1.30, 0.55)
    b.box("white", 0, 0, top + 0.22 + 0.55 + 0.045, 1.50, 1.50, 0.09)
    b.box("metal", 0, 0, top + 0.22 + 0.55 + 0.09 + 0.35, 0.05, 0.05, 0.70)


def asset_commercial_building(b):
    """Three-storey corner shop: framed shuttered windows, mullions, sills,
    striped awning, framed shopfront + door, storey bands, cornice, roof kit."""
    base = 0.1667
    body_h = 3.80
    top = base + body_h
    W, D = 2.80, 2.40
    fy = -D * 0.5          # front wall plane (y = -1.2)
    sy = W * 0.5           # side wall plane (x = +-1.4)
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("cream", 0, 0, base + body_h * 0.5, W, D, body_h)
    # road-coloured base course wrapping the walls above the plinth
    wrap_band(b, "road_base", W, D, base + 0.18, h=0.36, out=0.055)

    def front_window(x, zc, w, h, shutters=True):
        b.box("white", x, fy - 0.04, zc + h * 0.5 + 0.05, w + 0.26, 0.12, 0.10)
        b.box("white", x, fy - 0.06, zc - h * 0.5 - 0.05, w + 0.30, 0.16, 0.09)
        for sx in (-1, 1):
            b.box("white", x + sx * (w * 0.5 + 0.045), fy - 0.04, zc,
                  0.09, 0.12, h + 0.12)
        b.box("glass", x, fy - 0.015, zc, w, 0.05, h)
        b.box("white", x, fy - 0.045, zc, 0.045, 0.045, h)
        b.box("white", x, fy - 0.045, zc + h * 0.15, w, 0.045, 0.045)
        if shutters:
            for sx in (-1, 1):
                b.box("shutters", x + sx * (w * 0.5 + 0.20), fy - 0.03, zc,
                      0.15, 0.05, h + 0.04)

    def side_window(sx, yc, zc, w, h):
        wx = sx * sy
        fx = wx + sx * 0.04
        b.box("white", fx, yc, zc + h * 0.5 + 0.05, 0.12, w + 0.26, 0.10)
        b.box("white", fx, yc, zc - h * 0.5 - 0.05, 0.16, w + 0.30, 0.09)
        for sy2 in (-1, 1):
            b.box("white", fx, yc + sy2 * (w * 0.5 + 0.045), zc,
                  0.12, 0.09, h + 0.12)
        b.box("glass", wx + sx * 0.015, yc, zc, 0.05, w, h)
        b.box("white", fx + sx * 0.005, yc, zc, 0.045, 0.045, h)
        b.box("white", fx + sx * 0.005, yc, zc + h * 0.15, 0.045, w, 0.045)
        for sy2 in (-1, 1):
            b.box("shutters", wx + sx * 0.03, yc + sy2 * (w * 0.5 + 0.20), zc,
                  0.05, 0.15, h + 0.04)

    def band(z, h=0.14, out=0.06):
        # wrap-around storey band, embedded 0.02 into the wall
        b.box("white", 0, fy + out * 0.5 - 0.01, z, W + out * 2, out + 0.02, h)
        b.box("white", 0, -fy - out * 0.5 + 0.01, z, W + out * 2, out + 0.02, h)
        b.box("white", sy + out * 0.5 - 0.01, 0, z, out + 0.02, D - 0.02, h)
        b.box("white", -sy - out * 0.5 + 0.01, 0, z, out + 0.02, D - 0.02, h)

    # --- ground floor shopfront ---
    z_store = base + 1.60
    # corner pilasters (white) framing the facade
    for sx in (-1, 1):
        b.box("white", sx * (sy - 0.02), fy - 0.02, base + 1.80, 0.16, 0.14, 3.50)
    # door: wood leaf + frame + knob + step + small lit pane
    b.box("wood", 0.0, fy - 0.035, base + 0.55, 0.62, 0.07, 1.06)
    b.box("white", 0.0, fy - 0.04, base + 1.12, 0.84, 0.12, 0.10)
    for sx in (-1, 1):
        b.box("white", sx * 0.37, fy - 0.04, base + 0.55, 0.10, 0.12, 1.08)
    b.box("lit_glass", 0.0, fy - 0.075, base + 0.78, 0.36, 0.03, 0.40)
    b.box("metal", 0.22, fy - 0.09, base + 0.52, 0.06, 0.06, 0.12)
    b.box("road_base", 0.0, fy - 0.28, 0.06, 1.00, 0.42, 0.12)
    # shop windows either side of the door, with a raised display plinth
    for sx in (-1, 1):
        cx = sx * 0.84
        b.box("white", cx, fy - 0.04, base + 1.00 + 0.47, 1.10, 0.12, 0.10)
        b.box("white", cx, fy - 0.06, base + 1.00 - 0.46, 1.16, 0.16, 0.09)
        for dx in (-0.52, 0.52):
            b.box("white", cx + dx, fy - 0.04, base + 1.00, 0.08, 0.12, 0.94)
        b.box("glass", cx, fy - 0.015, base + 1.00, 0.96, 0.05, 0.86)
        b.box("white", cx, fy - 0.045, base + 1.00, 0.045, 0.045, 0.86)
        b.box("shutters", cx, fy - 0.03, base + 0.13, 0.98, 0.07, 0.14)
    # striped awning: alternating orange/white panels + front lip + brackets
    aw_x0, aw_w = -1.30, 0.52
    for k in range(5):
        b.box("orange" if k % 2 == 0 else "white", aw_x0 + 0.26 + k * aw_w,
              fy - 0.40, base + 1.66, aw_w + 0.01, 0.74, 0.07)
    b.box("white", 0, fy - 0.78, base + 1.62, 2.64, 0.06, 0.14)
    for sx in (-1, 1):
        b.box("metal", sx * 1.18, fy - 0.12, base + 1.59, 0.05, 0.62, 0.05)
    # shop sign strip above the awning
    b.box("white", 0, fy - 0.05, base + 1.84, 1.50, 0.08, 0.20)
    b.box("orange", 0, fy - 0.06, base + 1.84, 1.10, 0.07, 0.10)

    # --- storey bands ---
    band(1.90)
    band(3.00)

    # --- upper floor windows (front) ---
    for x in (-0.85, 0.0, 0.85):
        front_window(x, 2.50, 0.58, 0.80)
        front_window(x, 3.48, 0.58, 0.70)
    # two flower boxes on the 2nd floor outer windows
    for s in (-1, 1):
        cx = s * 0.85
        b.box("wood", cx, fy - 0.15, 2.50 - 0.40 - 0.20, 0.64, 0.18, 0.15)
        for k in (-0.22, 0.0, 0.22):
            b.sphere("leaf", cx + k, fy - 0.15, 2.50 - 0.40 - 0.11, 0.06)
            b.sphere("pink" if k == 0 else "yellow", cx + k, fy - 0.17,
                     2.50 - 0.40 - 0.05, 0.042)

    # --- side windows (2 per floor per side) ---
    for zc, h in ((2.50, 0.80), (3.48, 0.70)):
        for yc in (-0.50, 0.50):
            side_window(-1, yc, zc, 0.52, h)
            side_window(1, yc, zc, 0.52, h)

    # --- roof: cornice, cap, AC unit, vent pipe ---
    b.box("white", 0, 0, top + 0.07, W + 0.20, D + 0.20, 0.14)
    b.box("white", 0, 0, top + 0.14 + 0.04, W + 0.30, D + 0.30, 0.08)
    b.box("concrete_dark", 0.70, 0.40, top + 0.22 + 0.14, 0.70, 0.50, 0.28)
    b.cyl("metal", -0.80, 0.55, top + 0.18, top + 0.62, 0.09, 0.09, segs=8)
    b.cyl("concrete_dark", 0.0, -0.60, top + 0.18, top + 0.36, 0.28, 0.22, segs=8)


def asset_commercial_modern(b):
    """Single-storey modern glass storefront: white box, full-height glass
    bays with aluminium mullions, grey kick plate + fascia, wood/orange
    entrance canopy, sign strip. Detailed on all four sides (back: glazed bays
    + service door; sides: framed shop windows + sign panels)."""
    base = 0.1667
    W, D = 3.00, 2.60
    body_h = 2.70
    top = base + body_h
    fy, by, sx = -D * 0.5, D * 0.5, W * 0.5
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("white", 0, 0, base + body_h * 0.5, W, D, body_h)
    # kick plate + top fascia band wrap around all sides
    wrap_band(b, "panel", W, D, base + 0.30, h=0.48, out=0.055)
    wrap_band(b, "white", W, D, top - 0.19, h=0.34, out=0.06)

    bay = 0.64
    gx0 = -1.28
    gz0 = base + 0.44
    gh = 1.46

    def bays(sign, plane, gz, ghh, glass_a, glass_b):
        for k in range(4):
            cx = gx0 + (k + 0.5) * bay
            _face_box(b, glass_a if k % 2 == 0 else glass_b, "y", sign, plane, cx, 0.02,
                      gz + ghh * 0.5, bay - 0.06, 0.05, ghh)
            _face_box(b, "metal_light", "y", sign, plane, gx0 + k * bay, 0.05,
                      gz + ghh * 0.5, 0.07, 0.09, ghh + 0.04)
        _face_box(b, "metal_light", "y", sign, plane, gx0 + 4 * bay, 0.05,
                  gz + ghh * 0.5, 0.07, 0.09, ghh + 0.04)
        _face_box(b, "metal_light", "y", sign, plane, 0.0, 0.05,
                  gz + ghh + 0.04, 4 * bay + 0.10, 0.10, 0.08)
        _face_box(b, "metal_light", "y", sign, plane, 0.0, 0.05,
                  gz - 0.04, 4 * bay + 0.10, 0.10, 0.08)

    # front glass wall + double glass door (bay 2)
    bays(-1, fy, gz0, gh, "glass_light", "glass")
    dx = gx0 + 2.5 * bay
    _face_box(b, "glass_dark", "y", -1, fy, dx, 0.075, base + 1.02, 0.92, 0.05, 1.36)
    for s in (-1, 1):
        _face_box(b, "metal_light", "y", -1, fy, dx + s * 0.48, 0.09, base + 1.02, 0.06, 0.08, 1.40)
        _face_box(b, "metal_light", "y", -1, fy, dx + s * 0.80, 0.06, base + 1.86, 0.06, 0.22, 0.10)
    _face_box(b, "metal_light", "y", -1, fy, dx, 0.09, base + 1.74, 1.02, 0.08, 0.06)
    _face_box(b, "metal_light", "y", -1, fy, dx, 0.10, base + 1.02, 0.045, 0.07, 1.36)
    # canopy: wood deck + orange front lip + metal drop bars
    b.box("wood_light", dx, fy - 0.42, base + 1.80, 1.80, 0.92, 0.10)
    b.box("orange", dx, fy - 0.89, base + 1.75, 1.80, 0.07, 0.18)
    for s in (-1, 1):
        b.box("metal_light", dx + s * 0.80, fy - 0.80, base + 1.74, 0.05, 0.05, 0.22)
    # sign strip left of the entrance
    sx0 = gx0 + 0.30
    _face_box(b, "panel", "y", -1, fy, sx0, 0.05, 2.29, 0.86, 0.07, 0.22)
    _face_box(b, "orange", "y", -1, fy, sx0, 0.06, 2.29, 0.54, 0.06, 0.11)
    # corner piers, front and back
    for s in (-1, 1):
        for plane, sg in ((fy, -1), (by, 1)):
            _face_box(b, "panel_light", "y", sg, plane, s * (sx - 0.08), 0.05,
                      base + 1.26, 0.16, 0.14, 2.42)

    # back (+Y): glazed bays + service door + sign strip + step
    gzb = base + 0.62
    ghb = 1.22
    bays(1, by, gzb, ghb, "glass", "glass_light")
    wall_door(b, "y", 1, by, 0.72, base, w=0.64, h=1.30, leaf="panel",
              frame="metal_light", pane="lit_glass")
    b.box("panel_light", 0.72, by + 0.22, 0.06, 0.84, 0.36, 0.12)
    _face_box(b, "panel", "y", 1, by, -0.78, 0.05, 2.29, 0.94, 0.07, 0.22)
    _face_box(b, "metal", "y", 1, by, 0.0, 0.04, base + 1.90, 0.70, 0.05, 0.14)

    # sides (+-X): tall framed shop window + panel/orange sign strip
    for s in (-1, 1):
        wall_window(b, "x", s, s * sx, 0.0, base + 1.20, 1.10, 1.30,
                    frame="metal_light", glass="glass", mullion=True, horizontal=False)
        _face_box(b, "panel", "x", s, s * sx, 0.0, 0.05, 2.29, 1.14, 0.07, 0.22)
        _face_box(b, "orange", "x", s, s * sx, 0.0, 0.06, 2.29, 0.70, 0.06, 0.10)

    # roof: cap, AC unit, vent
    b.box("white", 0, 0, top + 0.06, W + 0.16, D + 0.16, 0.12)
    b.box("panel", 0.70, 0.50, top + 0.12 + 0.14, 0.75, 0.55, 0.28)
    b.cyl("metal", -0.80, 0.55, top + 0.12, top + 0.46, 0.08, 0.08, segs=8)


def asset_office_glass(b):
    """Six-storey glass curtain-wall office block: dark teal glass, light
    aluminium mullion grid + floor bands on all four sides, white corner
    piers, front entrance with white portal + slim metal canopy, ground
    shopfront windows on sides, back service door; roof bulkhead + AC + mast."""
    base = 0.1667
    W = D = 2.85
    floors = 6
    fh = 0.85
    body_h = floors * fh
    top = base + body_h
    sx = W * 0.5
    fy, by = -D * 0.5, D * 0.5
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("glass_dark", 0, 0, base + body_h * 0.5, W, D, body_h)
    # floor bands wrapping all sides
    for f in range(floors + 1):
        wrap_band(b, "metal_light", W, D, base + f * fh, h=0.09, out=0.045)
    # vertical mullions (3 interior divisions per side)
    span = W - 0.24
    for k in range(1, 4):
        u = -span * 0.5 + span * k / 4
        for s in (-1, 1):
            _face_box(b, "metal_light", "y", s, s * D * 0.5, u, 0.04,
                      base + body_h * 0.5, 0.05, 0.07, body_h)
            _face_box(b, "metal_light", "x", s, s * W * 0.5, u, 0.04,
                      base + body_h * 0.5, 0.05, 0.07, body_h)
    # white corner piers
    for cx in (-1, 1):
        for cy in (-1, 1):
            b.box("white", cx * (sx - 0.06), cy * (sx - 0.06),
                  base + body_h * 0.5, 0.16, 0.16, body_h + 0.06)
    # front entrance: white portal frame + glass door + canopy + gold sign
    for s in (-1, 1):
        b.box("white", s * 0.55, fy - 0.03, base + 0.78, 0.10, 0.10, 1.56)
    b.box("white", 0.0, fy - 0.03, base + 1.56, 1.20, 0.10, 0.10)
    wall_door(b, "y", -1, fy, 0.0, base, w=0.86, h=1.30, leaf="glass_light",
              frame="metal_light", pane=None)
    _face_box(b, "metal_light", "y", -1, fy, 0.0, 0.09, base + 0.65, 0.045, 0.06, 1.30)
    b.box("metal_light", 0.0, fy - 0.42, base + 1.70, 1.44, 0.84, 0.07)
    b.box("gold", 0.0, fy - 0.82, base + 1.70, 1.44, 0.05, 0.11)
    b.box("white", 0.0, fy - 0.04, base + 1.94, 1.05, 0.08, 0.20)
    b.box("gold", 0.0, fy - 0.06, base + 1.94, 0.72, 0.06, 0.10)
    for s in (-1, 1):
        wall_window(b, "y", -1, fy, s * 0.96, base + 0.72, 0.55, 0.95,
                    frame="white", glass="glass_light", mullion=True, horizontal=True)
    # back (+Y): service door + lit office window
    wall_door(b, "y", 1, by, 0.25, base, w=0.58, h=1.20, leaf="panel",
              frame="metal_light", pane="lit_glass")
    b.box("metal_light", 0.25, by + 0.04, base + 1.44, 0.84, 0.10, 0.08)
    wall_window(b, "y", 1, by, -0.80, base + 0.72, 0.55, 0.95,
                frame="white", glass="glass", mullion=True, horizontal=True)
    # side ground-floor windows
    for s in (-1, 1):
        for u in (-0.55, 0.55):
            wall_window(b, "x", s, s * sx, u, base + 0.72, 0.55, 0.95,
                        frame="white", glass="glass", mullion=True, horizontal=True)
    # roof: white parapet cap, dark roof, bulkhead, AC, vent, mast
    b.box("white", 0, 0, top + 0.10, W + 0.14, D + 0.14, 0.20)
    b.box("roof_dark", 0, 0, top + 0.20, W - 0.16, D - 0.16, 0.04)
    b.box("panel_light", -0.55, 0.45, top + 0.20 + 0.25, 1.05, 0.85, 0.50)
    b.box("panel", 0.62, -0.55, top + 0.22 + 0.16, 0.62, 0.50, 0.32)
    b.cyl("metal", 0.62, 0.60, top + 0.22, top + 0.60, 0.09, 0.09, segs=8)
    b.cyl("metal", 0.0, 0.0, top + 0.24, top + 1.15, 0.035, 0.02, segs=6)


def asset_hotel(b):
    """Four-storey brick hotel: stone plinth, cream floor bands + cornice,
    framed shuttered windows (front), cream-framed back windows, side windows,
    small balconies with metal rails, wood double-door lobby with canopy + gold
    sign, back fire escape (platforms + ladder), roof water tank + AC."""
    base = 0.1667
    W, D = 2.80, 2.40
    floors = 4
    fh = 0.90
    body_h = floors * fh
    top = base + body_h
    fy, by, sx = -D * 0.5, D * 0.5, W * 0.5
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("brick", 0, 0, base + body_h * 0.5, W, D, body_h)
    wrap_band(b, "concrete_dark", W, D, base + 0.16, h=0.32, out=0.05)
    for f in range(1, floors):
        wrap_band(b, "cream", W, D, base + f * fh, h=0.10, out=0.055)
    wrap_band(b, "cream", W, D, top - 0.10, h=0.20, out=0.07)

    for f in range(floors):
        zc = base + f * fh + fh * 0.56
        if f == 0:
            for u in (-0.86, 0.86):
                wall_window(b, "y", -1, fy, u, base + 0.86, 0.56, 1.05,
                            frame="white", glass="glass")
            for s in (-1, 1):
                for u in (-0.42, 0.42):
                    wall_window(b, "x", s, s * sx, u, base + 0.86, 0.56, 1.05,
                                frame="white", glass="glass")
            wall_door(b, "y", 1, by, 0.0, base, w=0.58, h=1.20, leaf="metal",
                      frame="metal_light", pane="lit_glass")
            wall_window(b, "y", 1, by, 0.86, base + 0.86, 0.50, 1.00,
                        frame="white", glass="glass")
            wall_window(b, "y", 1, by, -0.86, base + 0.86, 0.50, 1.00,
                        frame="white", glass="glass")
            continue
        for u in (-0.86, 0.0, 0.86):
            wall_window(b, "y", -1, fy, u, zc, 0.42, 0.56, frame="white",
                        glass="glass", shutters="shutters" if u != 0.0 else None)
        for u in (-0.86, 0.0, 0.86):
            wall_window(b, "y", 1, by, u, zc, 0.42, 0.56, frame="white", glass="glass")
        for s in (-1, 1):
            for u in (-0.42, 0.42):
                wall_window(b, "x", s, s * sx, u, zc, 0.42, 0.56, frame="white", glass="glass")
        _balcony(b, "y", -1, fy, 0.0, zc)

    # lobby entrance: wood double door + sidelights + canopy + sign + step
    wall_door(b, "y", -1, fy, 0.0, base, w=0.92, h=1.22, leaf="wood",
              frame="white", pane="lit_glass")
    for s in (-1, 1):
        wall_window(b, "y", -1, fy, s * 0.745, base + 0.85, 0.22, 1.00,
                    frame="white", glass="lit_glass", mullion=False, horizontal=False)
    b.box("concrete", 0.0, fy - 0.26, 0.06, 1.25, 0.40, 0.12)
    b.box("white", 0.0, fy - 0.40, base + 1.56, 1.70, 0.80, 0.10)
    b.box("gold", 0.0, fy - 0.79, base + 1.54, 1.70, 0.06, 0.16)
    for s in (-1, 1):
        b.box("metal", s * 0.76, fy - 0.70, base + 1.50, 0.05, 0.05, 0.22)
    b.box("white", 0.0, fy - 0.05, base + 1.82, 1.30, 0.08, 0.22)
    b.box("gold", 0.0, fy - 0.06, base + 1.82, 0.90, 0.07, 0.11)

    # back fire escape: landing platforms at floors 1..3 + ladder
    for f in range(1, floors):
        b.box("metal", 0.0, by + 0.19, base + f * fh - 0.36, 1.10, 0.34, 0.05)
        b.box("metal", 0.0, by + 0.35, base + f * fh - 0.16, 1.10, 0.04, 0.04)
        for s in (-1, 1):
            b.box("metal", s * 0.53, by + 0.35, base + f * fh - 0.26, 0.04, 0.04, 0.34)
    for s in (-1, 1):
        b.box("metal", s * 0.30, by + 0.30, base + 1.55, 0.05, 0.05, 3.00)
    for k in range(9):
        b.box("metal", 0.0, by + 0.30, base + 0.25 + k * 0.33, 0.60, 0.04, 0.04)

    # roof: cornice cap + dark roof + water tank on legs + AC + vent
    b.box("cream", 0, 0, top + 0.06, W + 0.22, D + 0.22, 0.12)
    b.box("roof_dark", 0, 0, top + 0.13, W - 0.14, D - 0.14, 0.03)
    b.cyl("concrete_dark", 0.55, 0.30, top + 0.30, top + 0.78, 0.26, 0.26, segs=8)
    for lx in (-1, 1):
        for ly in (-1, 1):
            b.box("metal", 0.55 + lx * 0.16, 0.30 + ly * 0.16, top + 0.22, 0.04, 0.04, 0.16)
    b.box("panel", -0.58, -0.20, top + 0.13 + 0.13, 0.62, 0.52, 0.26)
    b.cyl("metal", -0.58, 0.50, top + 0.13, top + 0.45, 0.07, 0.07, segs=8)


def asset_warehouse(b):
    """Low wide industrial warehouse: grey panel walls with light rib
    pilasters, white fascia band, two slatted roller doors + loading aprons on
    the front, one roller door + service door on the back, high strip windows
    and personnel doors on the sides, roof skylights, vents and AC."""
    base = 0.1667
    W, D = 3.00, 2.70
    body_h = 2.05
    top = base + body_h
    fy, by, sx = -D * 0.5, D * 0.5, W * 0.5
    b.box("road_base", 0, 0, base * 0.5, 3.333, 3.333, base)
    b.box("panel", 0, 0, base + body_h * 0.5, W, D, body_h)
    # vertical rib pilasters on all four sides
    for k in (-2, -1, 0, 1, 2):
        for s in (-1, 1):
            _face_box(b, "panel_light", "y", s, s * D * 0.5, k * 0.75, 0.035,
                      base + body_h * 0.5, 0.10, 0.08, body_h)
    for k in (-1, 0, 1):
        for s in (-1, 1):
            _face_box(b, "panel_light", "x", s, s * W * 0.5, k * 0.75, 0.035,
                      base + body_h * 0.5, 0.10, 0.08, body_h)
    wrap_band(b, "concrete_dark", W, D, base + 0.12, h=0.24, out=0.045)
    wrap_band(b, "white", W, D, top - 0.14, h=0.26, out=0.06)

    def roller(sign, plane, cx):
        _face_box(b, "panel_light", "y", sign, plane, cx, 0.06, base + 0.82,
                  1.02, 0.06, 1.26)
        for k in range(6):
            _face_box(b, "panel", "y", sign, plane, cx, 0.095,
                      base + 0.30 + k * 0.20, 0.96, 0.03, 0.05)
        for s in (-1, 1):
            _face_box(b, "metal", "y", sign, plane, cx + s * 0.55, 0.075,
                      base + 0.82, 0.07, 0.08, 1.34)
        _face_box(b, "metal", "y", sign, plane, cx, 0.075, base + 1.48,
                  1.18, 0.08, 0.07)
        _face_box(b, "panel", "y", sign, plane, cx, 0.10, base + 0.10,
                  1.02, 0.03, 0.10)

    # front: two roller doors + aprons
    for cx in (-0.80, 0.80):
        roller(-1, fy, cx)
        b.box("apron", cx, fy - 0.26, 0.06, 1.16, 0.42, 0.12)
    _face_box(b, "white", "y", -1, fy, 0.0, 0.06, top - 0.42, 1.10, 0.07, 0.20)
    _face_box(b, "orange", "y", -1, fy, 0.0, 0.07, top - 0.42, 0.72, 0.06, 0.09)
    # back: one roller door + apron + personnel door + high strip windows + vent
    roller(1, by, 0.55)
    b.box("apron", 0.55, by + 0.26, 0.06, 1.16, 0.42, 0.12)
    wall_door(b, "y", 1, by, -0.92, base, w=0.52, h=1.10, leaf="metal",
              frame="panel_light", pane="lit_glass")
    for u in (-0.75, 0.75):
        wall_window(b, "y", 1, by, u, base + 1.60, 0.44, 0.18,
                    frame="metal_light", glass="glass", mullion=False, horizontal=False)
    _face_box(b, "metal", "y", 1, by, 0.0, 0.04, 2.00, 0.80, 0.05, 0.12)
    # sides: high strip windows between pilasters + personnel doors
    for s in (-1, 1):
        for u in (-0.38, 0.38):
            wall_window(b, "x", s, s * sx, u, base + 1.42, 0.38, 0.34,
                        frame="metal_light", glass="glass", mullion=False, horizontal=False)
        wall_door(b, "x", s, s * sx, -0.80, base, w=0.50, h=1.08, leaf="metal",
                  frame="panel_light", pane="lit_glass")
    # roof: white cap, dark roof, skylights, vents, AC
    b.box("white", 0, 0, top + 0.03, W + 0.14, D + 0.14, 0.06)
    b.box("roof_dark", 0, 0, top + 0.08, W - 0.10, D - 0.10, 0.08)
    for cx in (-0.80, 0.0, 0.80):
        b.box("glass_light", cx, 0.20, top + 0.14, 0.52, 1.20, 0.08)
    b.box("panel", 0.0, -0.75, top + 0.12 + 0.14, 0.95, 0.55, 0.28)
    b.cyl("metal", 0.85, -0.70, top + 0.10, top + 0.45, 0.10, 0.10, segs=8)
    b.cyl("metal", -0.85, -0.70, top + 0.10, top + 0.40, 0.08, 0.08, segs=8)


def asset_basketball_court(b):
    # Floor stack: concrete slab -> dark apron -> red court
    b.box("concrete", 0, 0, 0.05, 6.20, 4.40, 0.10)
    b.box("apron", 0, 0, 0.106, 5.80, 4.00, 0.012)
    b.box("red", 0, 0, 0.115, 4.90, 3.10, 0.018)
    # Blue keys (paint)
    for sx in (-1, 1):
        b.box("blue", sx * 1.875, 0, 0.124 + 0.004, 1.15, 1.35, 0.008)
    # White lines (slightly above keys)
    lz = 0.124 + 0.006
    lh = 0.012
    for x in (-2.45, 2.45):
        b.box("white", x, 0, lz, 0.05, 3.10, lh)
    for y in (-1.55, 1.55):
        b.box("white", 0, y, lz, 4.90, 0.05, lh)
    b.box("white", 0, 0, lz, 0.05, 3.10, lh)
    b.ring("white", 0, 0, 0.124, 0.124 + 0.012, 0.34, 0.40, segs=10)
    # Three-point arcs (semicircles toward the centre court)
    b.arc_ring("white", 2.28, 0, 0.124, 0.136, 1.36, 1.42, 95, 265, segs=10)
    b.arc_ring("white", -2.28, 0, 0.124, 0.136, 1.36, 1.42, -85, 85, segs=10)
    # Hoops
    for sx in (-1, 1):
        px = sx * 2.80
        b.box("metal", px, 0, 1.20, 0.12, 0.12, 2.40)
        b.box("metal", px - sx * 0.27, 0, 2.05, 0.54, 0.06, 0.06)
        bx = px - sx * 0.42
        b.box("white", bx, 0, 2.05, 0.06, 0.95, 0.62)
        b.box("rim", bx - sx * 0.035, 0, 1.92, 0.07, 0.40, 0.28)
        rx = bx - sx * 0.23
        b.ring("rim", rx, 0, 1.68, 1.72, 0.175, 0.215, segs=10)
        b.box("metal", bx - sx * 0.05, 0, 1.70, 0.10, 0.05, 0.05)
    # Perimeter fence (posts + two rails)
    for y in (-2.12, 2.12):
        for x in (-3.0, -1.5, 0.0, 1.5, 3.0):
            b.box("metal", x, y, 0.525, 0.06, 0.06, 1.05)
        for z in (0.52, 0.98):
            b.box("metal", 0, y, z, 6.14, 0.04, 0.04)
    for x in (-3.02, 3.02):
        b.box("metal", x, 0, 0.525, 0.06, 0.06, 1.05)
        for z in (0.52, 0.98):
            b.box("metal", x, 0, z, 0.04, 4.28, 0.04)


def asset_parking_lot(b):
    """3.333 m parking tile: dark asphalt slab, 2 perpendicular bays painted in
    the north half (opening south toward the road it snaps to), concrete wheel
    stops. Top matches the kit road surface (0.1217 m) so parked cars sit at
    y = 0.1217 exactly like cars on the roads."""
    W = 3.3333
    top = 0.12167
    b.box("asphalt", 0, 0, top * 0.5, W, W, top)
    # Godot z = -Blender y: bays at Godot z -1.60..0.85 -> Blender y -0.85..1.60
    lz = top + 0.004
    lh = 0.008
    # 3 separator lines (outer edges at +-1.55 and middle at 0), bay depth 2.45
    for x in (-1.55, 0.0, 1.55):
        b.box("paint_white", x, 0.375, lz, 0.09, 2.45, lh)
    # closed back line at the north end (Blender y = +1.595)
    b.box("paint_white", 0.0, 1.595, lz, 3.19, 0.09, lh)
    # wheel stops 0.35 m in front of the back line, one per bay
    for bx in (-0.775, 0.775):
        b.box("concrete", bx, 1.22, top + 0.045, 0.95, 0.16, 0.09)


ASSETS = {
    "skyscraper_A": asset_skyscraper_a,
    "skyscraper_B": asset_skyscraper_b,
    "commercial_building": asset_commercial_building,
    "commercial_modern": asset_commercial_modern,
    "office_glass": asset_office_glass,
    "hotel": asset_hotel,
    "warehouse": asset_warehouse,
    "basketball_court": asset_basketball_court,
    "parking_lot": asset_parking_lot,
}


def build(name):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    MADE_MATERIALS.clear()
    b = MeshBuilder()
    ASSETS[name](b)
    obj, used = b.build(name)
    me = obj.data
    bm = bmesh.new()
    bm.from_mesh(me)
    boundary = sum(1 for e in bm.edges if len(e.link_faces) == 1)
    nonmanifold = sum(1 for e in bm.edges if len(e.link_faces) > 2)
    tris = sum(len(p.vertices) - 2 for p in me.polygons)
    bm.free()
    xs = [v.co.x for v in me.vertices]
    ys = [v.co.y for v in me.vertices]
    zs = [v.co.z for v in me.vertices]
    os.makedirs(OUT_DIR, exist_ok=True)
    dst = os.path.join(OUT_DIR, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB",
                              export_apply=True, use_selection=False)
    print("[make] %-20s verts=%4d tris=%5d mats=%2d boundary=%d nonmanifold=%d "
          "bounds=(%.3f,%.3f,%.3f)..(%.3f,%.3f,%.3f) %.0f KB" % (
              name, len(me.vertices), tris, len(used), boundary, nonmanifold,
              min(xs), min(ys), min(zs), max(xs), max(ys), max(zs),
              os.path.getsize(dst) / 1024.0))
    return boundary == 0 and nonmanifold == 0


def main():
    only = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ok = True
    for name in ASSETS:
        if only and name not in only:
            continue
        ok = build(name) and ok
    print("[make] all closed:", ok)


if __name__ == "__main__":
    main()
