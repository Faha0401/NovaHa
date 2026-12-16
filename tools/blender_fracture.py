"""Cell Fracture on ONE building mesh, then (optionally) export GLB.

CLI usage (headless):
  blender.exe --background --python tools/blender_fracture.py -- <input.gltf> <output.glb>
      [count] [margin] [thickness] [spacing] [seed] [floors]

Importable from inside Blender (GUI connector):
  import blender_fracture
  shards = blender_fracture.fracture_building(src, count=20, margin=0.0, ...)
  blender_fracture.export_glb(shards, dst)

The Cell Fracture extension (bl_ext.blender_org.cell_fracture) must already be
installed and enabled in the user's Blender profile.

Why this script exists instead of calling the operator directly:
  * The kit buildings are single-surface shells with 589 islands and mixed
    normals. Before fracture they are: normals recalced outward, solidified
    (offset -1) so every wall has thickness and the Boolean gets a real solid.
  * Cell Fracture's own Boolean modifier uses the default EXACT solver, which
    silently returns empty results for many cells on this mesh. The same
    intersection with the MANIFOLD solver works (FLOAT is the fallback).
  * Seed points are a jittered grid (not random vertices) so shards are
    roughly even instead of one giant piece plus crumbs.
  * Cut faces get a second material slot (`fracture_concrete`), so the broken
    insides read as concrete instead of garbled atlas texture.

Pass the *withoutBase* mesh: the base slab is exported / placed separately.
"""
import random
import sys
import time

import addon_utils
import bmesh
import bpy
from mathutils import Matrix, Vector

EXT = "bl_ext.blender_org.cell_fracture"
CONCRETE_COLOR = (0.42, 0.40, 0.37, 1.0)


def combined_bounds(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    n = 0
    for obj in objs:
        for v in obj.data.vertices:
            w = obj.matrix_world @ v.co
            for i in range(3):
                lo[i] = min(lo[i], w[i])
                hi[i] = max(hi[i], w[i])
            n += 1
    return lo, hi, n


def make_seed_points(obj, spacing, rng_seed, grid=None):
    """Jittered grid of seed points inside obj's world bounding box.

    `grid` (nx, ny, nz) overrides the spacing-derived grid so a small prop can
    be cut into an exact, small number of shards (3-10) even when its bounding
    box is long and thin.
    """
    rng = random.Random(rng_seed)
    corners = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    lo = Vector((min(c.x for c in corners), min(c.y for c in corners), min(c.z for c in corners)))
    hi = Vector((max(c.x for c in corners), max(c.y for c in corners), max(c.z for c in corners)))
    size = hi - lo
    if grid is not None:
        nx, ny, nz = [max(1, int(g)) for g in grid]
    else:
        nx = max(1, int(round(size.x / spacing)))
        ny = max(1, int(round(size.y / spacing)))
        nz = max(1, int(round(size.z / spacing)))
    pts = []
    for ix in range(nx):
        for iy in range(ny):
            for iz in range(nz):
                c = Vector((
                    lo.x + (ix + 0.5) * size.x / nx,
                    lo.y + (iy + 0.5) * size.y / ny,
                    lo.z + (iz + 0.5) * size.z / nz,
                ))
                cell = Vector((size.x / nx, size.y / ny, size.z / nz))
                jitter = cell * 0.30
                c += Vector((
                    rng.uniform(-jitter.x, jitter.x),
                    rng.uniform(-jitter.y, jitter.y),
                    rng.uniform(-jitter.z, jitter.z),
                ))
                pts.append(c)
    return pts, (nx, ny, nz)


def build_cell_object(name, center, points, materials, cut_index):
    """Convex-hull helper mesh for one Voronoi cell, local to `center`."""
    bm = bmesh.new()
    for p in points:
        bm.verts.new(p)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.005)
    try:
        bmesh.ops.convex_hull(bm, input=bm.verts)
    except RuntimeError:
        pass
    bm.normal_update()
    for face in bm.faces:
        face.material_index = cut_index
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    for mat in materials:
        mesh.materials.append(mat)
    cell = bpy.data.objects.new(name, mesh)
    cell.location = center
    bpy.context.scene.collection.objects.link(cell)
    return cell


def _bounds_of(obj):
    pts = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def _intersect_ok(cell, mesh_new, bld_lo, bld_hi, tol=0.003):
    """A clipped shard must stay inside the building bounds and keep both the
    original facade material (0) and the cut material (last slot). The FLOAT
    Boolean solver sometimes returns the *unclipped* cell; reject those."""
    world = cell.matrix_world
    for v in mesh_new.vertices:
        w = world @ v.co
        if (w.x < bld_lo.x - tol or w.x > bld_hi.x + tol or
                w.y < bld_lo.y - tol or w.y > bld_hi.y + tol or
                w.z < bld_lo.z - tol or w.z > bld_hi.z + tol):
            return False
    cut = max(0, len(mesh_new.materials) - 1)
    has_surface = any(p.material_index != cut for p in mesh_new.polygons)
    has_cut = any(p.material_index == cut for p in mesh_new.polygons)
    return has_surface and has_cut


def intersect_with_building(cell, building):
    """Boolean INTERSECT of a cell against the building. Returns cell or None."""
    bld_lo, bld_hi = _bounds_of(building)
    for solver in ("MANIFOLD", "FLOAT"):
        mod = cell.modifiers.new("Boolean", "BOOLEAN")
        mod.operation = "INTERSECT"
        mod.object = building
        mod.solver = solver
        depsgraph = bpy.context.evaluated_depsgraph_get()
        cell_eval = cell.evaluated_get(depsgraph)
        mesh_new = bpy.data.meshes.new_from_object(cell_eval)
        cell.modifiers.remove(mod)
        if mesh_new is not None and len(mesh_new.vertices) > 0:
            if _intersect_ok(cell, mesh_new, bld_lo, bld_hi):
                old = cell.data
                cell.data = mesh_new
                if old.users == 0:
                    bpy.data.meshes.remove(old)
                return cell
            print("[fracture] rejected unclipped %s result from solver %s" % (cell.name, solver))
        if mesh_new is not None:
            bpy.data.meshes.remove(mesh_new)
    # No usable intersection (cell in empty air): drop the helper object so it
    # cannot leak into the GLB export as an unclipped slab.
    cell_mesh = cell.data
    bpy.data.objects.remove(cell, do_unlink=True)
    if cell_mesh.users == 0:
        bpy.data.meshes.remove(cell_mesh)
    return None


def make_concrete_material():
    concrete = bpy.data.materials.get("fracture_concrete")
    if concrete is None:
        concrete = bpy.data.materials.new("fracture_concrete")
        concrete.use_nodes = True
        bsdf = concrete.node_tree.nodes.get("Principled BSDF")
        if bsdf is not None:
            bsdf.inputs["Base Color"].default_value = CONCRETE_COLOR
            bsdf.inputs["Roughness"].default_value = 0.95
        concrete.diffuse_color = CONCRETE_COLOR
    return concrete


def add_floor_slabs(building, lo, hi, thickness, floors, slab_thickness=0.035, inset=0.012):
    """Append closed floor-slab boxes at storey boundaries into the building mesh.

    `lo`/`hi` are world-space bounds of the building; `floors` is the number of
    storeys (0/1 = no slabs). The slabs sit at the storey boundaries and their
    footprint is the *common* wall footprint measured from vertices near each
    storey line, inset by `inset` (slightly more than the wall `thickness`) so
    they stay a hair inside the inner wall face and never poke through the
    facade (which would z-fight), nor fuse with the walls (which would make the
    Boolean input non-manifold).
    """
    if floors < 2:
        return 0
    height = hi.z - lo.z
    storey = height / float(floors)
    wverts = [building.matrix_world @ v.co for v in building.data.vertices]
    # Footprint per storey line (band around z), intersected across all lines.
    bands = []
    for k in range(1, floors):
        z = lo.z + storey * k
        band = [v for v in wverts if abs(v.z - z) <= 0.10]
        if band:
            bands.append((
                min(v.x for v in band), max(v.x for v in band),
                min(v.y for v in band), max(v.y for v in band),
            ))
    fx0, fx1, fy0, fy1 = lo.x, hi.x, lo.y, hi.y
    for bx0, bx1, by0, by1 in bands:
        fx0 = max(fx0, bx0)
        fx1 = min(fx1, bx1)
        fy0 = max(fy0, by0)
        fy1 = min(fy1, by1)
    x0, x1 = fx0 + inset, fx1 - inset
    y0, y1 = fy0 + inset, fy1 - inset
    if x1 <= x0 or y1 <= y0:
        return 0
    bm = bmesh.new()
    bm.from_mesh(building.data)
    mat_index = len(building.data.materials) - 1
    made = 0
    for k in range(1, floors):
        z = lo.z + storey * k
        corners = [
            Vector((x0, y0, z - slab_thickness * 0.5)),
            Vector((x1, y0, z - slab_thickness * 0.5)),
            Vector((x1, y1, z - slab_thickness * 0.5)),
            Vector((x0, y1, z - slab_thickness * 0.5)),
            Vector((x0, y0, z + slab_thickness * 0.5)),
            Vector((x1, y0, z + slab_thickness * 0.5)),
            Vector((x1, y1, z + slab_thickness * 0.5)),
            Vector((x0, y1, z + slab_thickness * 0.5)),
        ]
        vs = [bm.verts.new(building.matrix_world.inverted() @ c) for c in corners]
        faces = [
            (0, 3, 2, 1), (4, 5, 6, 7),
            (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7),
        ]
        for f in faces:
            face = bm.faces.new([vs[i] for i in f])
            face.material_index = mat_index
        made += 1
    bm.normal_update()
    bm.to_mesh(building.data)
    bm.free()
    return made


def fracture_building(src, count=20, margin=0.0, thickness=0.010, spacing=0.0,
                      rng_seed=1, floors=0, reset_scene=True, preview_only=False,
                      grid=None, decimate=1.0, fill_holes=False):
    """Import `src`, solidify, fracture, remove the source, return shard objects.

    The objects are left in the current scene. When `reset_scene` is true the
    scene is emptied first (headless path); in the GUI pass False.
    `grid` (nx, ny, nz) forces the seed grid size (count then only skipped
    when spacing <= 0); small props use it to keep the shard count low.
    `fill_holes` closes open boundary loops (e.g. a heightfield terrain whose
    top/bottom seams are open) before the Boolean, which the MANIFOLD solver
    needs; thin open sheets are better handled with `thickness` (Solidify).
    """
    if reset_scene:
        bpy.ops.wm.read_factory_settings(use_empty=True)
    addon_utils.enable(EXT, default_set=True, persistent=True)
    print("[fracture] addon enabled:", EXT in bpy.context.preferences.addons)
    from bl_ext.blender_org.cell_fracture import fracture_cell_calc

    bpy.ops.import_scene.gltf(filepath=src)
    objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    print("[fracture] imported meshes:", [(o.name, len(o.data.vertices), len(o.data.polygons)) for o in objs])
    if not objs:
        raise SystemExit("no mesh imported")
    building = objs[0]
    if len(objs) > 1:
        # Multi-object assets (e.g. cars: body + 4 wheels) are joined into one
        # mesh first so the single-mesh pipeline below sees the whole asset.
        bpy.ops.object.select_all(action="DESELECT")
        for o in objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = building
        bpy.ops.object.join()
        objs = [building]
        print("[fracture] joined meshes: verts=%d polys=%d" % (
            len(building.data.vertices), len(building.data.polygons)))

    # glTF stores separate vertices at material/normal seams, so an imported GLB
    # breaks into disconnected faces (non-manifold for the Boolean). Weld the
    # duplicates back together before fracturing.
    bm = bmesh.new()
    bm.from_mesh(building.data)
    before_verts = len(bm.verts)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=0.0005)
    bm.to_mesh(building.data)
    bm.free()
    building.data.update()
    print("[fracture] welded verts: %d -> %d" % (before_verts, len(building.data.vertices)))

    if fill_holes:
        bm = bmesh.new()
        bm.from_mesh(building.data)
        boundary = [e for e in bm.edges if e.is_boundary]
        filled = 0
        if boundary:
            res = bmesh.ops.holes_fill(bm, edges=boundary, sides=0)
            filled = len(res.get("faces", []))
            bm.normal_update()
        remaining = sum(1 for e in bm.edges if e.is_boundary)
        bm.to_mesh(building.data)
        bm.free()
        building.data.update()
        print("[fracture] holes filled: boundary=%d -> filled=%d remaining=%d" % (
            len(boundary), filled, remaining))

    bpy.context.view_layer.objects.active = building
    bpy.ops.object.select_all(action="DESELECT")
    building.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.normals_make_consistent(inside=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    if decimate < 1.0:
        # Heavy source meshes (e.g. the vehicle pack: 100-180k verts) are
        # decimated before solidify/fracture so shards, colliders and GLBs stay
        # light enough for the game.
        mod = building.modifiers.new("Decimate", "DECIMATE")
        mod.decimate_type = "COLLAPSE"
        mod.ratio = decimate
        bpy.ops.object.modifier_apply(modifier=mod.name)
        print("[fracture] decimated: ratio=%.2f verts=%d polys=%d" % (
            decimate, len(building.data.vertices), len(building.data.polygons)))

    if thickness > 0.0:
        mod = building.modifiers.new("Solidify", "SOLIDIFY")
        mod.thickness = thickness
        mod.offset = -1.0
        bpy.ops.object.modifier_apply(modifier=mod.name)
        print("[fracture] solidified: thickness=%.3f verts=%d polys=%d" % (
            thickness, len(building.data.vertices), len(building.data.polygons)))

    concrete = make_concrete_material()
    building.data.materials.append(concrete)
    cut_index = len(building.data.materials) - 1
    print("[fracture] materials:", [m.name for m in building.data.materials])

    corners = [building.matrix_world @ Vector(c) for c in building.bound_box]
    lo = Vector((min(c.x for c in corners), min(c.y for c in corners), min(c.z for c in corners)))
    hi = Vector((max(c.x for c in corners), max(c.y for c in corners), max(c.z for c in corners)))
    size = hi - lo

    slabs = add_floor_slabs(building, lo, hi, thickness, floors)
    if slabs:
        print("[fracture] floor slabs added:", slabs)

    if spacing <= 0.0 and grid is None:
        volume = max(size.x * size.y * size.z, 1e-6)
        spacing = (volume / max(count, 1)) ** (1.0 / 3.0)
    seeds, used_grid = make_seed_points(building, spacing, rng_seed, grid=grid)
    print("[fracture] seeds=%d grid=%s spacing=%.3f" % (len(seeds), used_grid, spacing))

    t0 = time.time()
    verts_world = [building.matrix_world @ v.co for v in building.data.vertices]
    cells = fracture_cell_calc.points_as_bmesh_cells(
        verts_world, seeds, None, margin_bounds=0.05, margin_cell=margin)
    print("[fracture] voronoi cells:", len(cells))

    materials = list(building.data.materials)
    shards = []
    for i, (center, pts) in enumerate(cells):
        cell = build_cell_object("Shard_%03d" % i, center, pts, materials, cut_index)
        cell = intersect_with_building(cell, building)
        if cell is not None:
            shards.append(cell)

    old_meshes = {ob.data for ob in objs}
    bpy.data.objects.remove(building, do_unlink=True)
    for mesh in old_meshes:
        if mesh.users == 0:
            bpy.data.meshes.remove(mesh)
    print("[fracture] remaining building object removed")

    tris = sum(sum(len(p.vertices) - 2 for p in o.data.polygons) for o in shards)
    total_verts = sum(len(o.data.vertices) for o in shards)
    blo, bhi, _ = combined_bounds(shards)
    print("[fracture] seconds=%.2f shards=%d verts=%d tris=%d" % (time.time() - t0, len(shards), total_verts, tris))
    print("[fracture] bounds min(%.3f,%.3f,%.3f) max(%.3f,%.3f,%.3f)" % (blo.x, blo.y, blo.z, bhi.x, bhi.y, bhi.z))
    return shards


def export_glb(shards, dst):
    bpy.ops.object.select_all(action="DESELECT")
    for o in shards:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=dst, export_format="GLB", export_apply=True, use_selection=True)
    print("[fracture] exported", dst)


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if len(argv) < 2:
        raise SystemExit(
            "usage: blender_fracture.py -- <input.gltf> <output.glb> "
            "[count] [margin] [thickness] [spacing] [seed] [floors]"
        )
    src, dst = argv[0], argv[1]
    count = int(argv[2]) if len(argv) > 2 else 20
    margin = float(argv[3]) if len(argv) > 3 else 0.0
    thickness = float(argv[4]) if len(argv) > 4 else 0.010
    spacing = float(argv[5]) if len(argv) > 5 else 0.0
    rng_seed = int(argv[6]) if len(argv) > 6 else 1
    floors = int(argv[7]) if len(argv) > 7 else 0
    shards = fracture_building(src, count=count, margin=margin, thickness=thickness,
                               spacing=spacing, rng_seed=rng_seed, floors=floors)
    export_glb(shards, dst)


if __name__ == "__main__":
    main()
