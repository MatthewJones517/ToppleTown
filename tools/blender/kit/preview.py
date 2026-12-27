"""Headless EEVEE previews rendered from the exported GLBs (so what you see is
what the engine gets: names, vertex colours, normals)."""
import json
import os
import random
import subprocess
from math import radians, atan, sin, cos, pi

import bpy
from mathutils import Vector, Matrix

from .common import PALETTE, hex_to_linear, reset_scene
from .contract import SPECS, CATEGORIES
from .verify import import_glb

SKY = "#9CCBF2"
FLOOR = "#B9C4D0"
FACES = ("face_idle", "face_scared", "face_ko")


def _sock(sockets, ident):
    for s in sockets:
        if s.identifier == ident:
            return s
    raise KeyError(ident)


def preview_material(name):
    """Palette colour multiplied by the baked vertex colour."""
    base = name.split(".")[0]
    key = "pv_" + base
    m = bpy.data.materials.get(key)
    if m is not None:
        return m
    hexc, rough, metal = PALETTE[base]
    lin = hex_to_linear(hexc)
    m = bpy.data.materials.new(key)
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    vc = nt.nodes.new("ShaderNodeVertexColor")
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    _sock(mix.inputs, "Factor_Float").default_value = 1.0
    _sock(mix.inputs, "A_Color").default_value = (lin[0], lin[1], lin[2], 1.0)
    nt.links.new(vc.outputs["Color"], _sock(mix.inputs, "B_Color"))
    nt.links.new(_sock(mix.outputs, "Result_Color"), bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metal * 0.6
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    m.use_backface_culling = True
    return m


def flat_material(key, hexc, rough=0.9):
    m = bpy.data.materials.get(key)
    if m is not None:
        return m
    lin = hex_to_linear(hexc)
    m = bpy.data.materials.new(key)
    for n in m.node_tree.nodes:
        if n.bl_idname == "ShaderNodeBsdfPrincipled":
            n.inputs["Base Color"].default_value = (lin[0], lin[1], lin[2], 1.0)
            n.inputs["Roughness"].default_value = rough
    return m


def apply_preview_materials(objs):
    for o in objs:
        if o.type != "MESH":
            continue
        for slot in o.material_slots:
            if slot.material is not None and not slot.material.name.startswith("pv_"):
                slot.material = preview_material(slot.material.name)


def setup_scene(res=(800, 800), samples=24, sky=SKY, sun_dir=(-0.45, -0.62, 0.85), sun_energy=3.0, ambient=0.7):
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.render.image_settings.file_format = "PNG"
    sc.view_settings.view_transform = "Standard"
    try:
        sc.eevee.taa_render_samples = samples
        sc.eevee.use_shadows = True
    except Exception:
        pass
    w = bpy.data.worlds.new("pv_world")
    sc.world = w
    bg = None
    if w.node_tree is not None:
        for n in w.node_tree.nodes:
            if n.type == "BACKGROUND":
                bg = n
    lin = hex_to_linear(sky)
    if bg is not None:
        bg.inputs[0].default_value = (lin[0], lin[1], lin[2], 1.0)
        bg.inputs[1].default_value = ambient
    w.color = lin
    sun = bpy.data.lights.new("pv_sun", "SUN")
    sun.energy = sun_energy
    sun.angle = radians(6)
    so = bpy.data.objects.new("pv_sun", sun)
    sc.collection.objects.link(so)
    so.rotation_euler = (-Vector(sun_dir)).to_track_quat("-Z", "Y").to_euler()
    cam = bpy.data.cameras.new("pv_cam")
    co = bpy.data.objects.new("pv_cam", cam)
    sc.collection.objects.link(co)
    sc.camera = co
    return sc, co


def add_floor(z, size=400.0, color=FLOOR):
    me = bpy.data.meshes.new("pv_floor")
    s = size
    me.from_pydata([(-s, -s, z), (s, -s, z), (s, s, z), (-s, s, z)], [], [(0, 1, 2, 3)])
    ob = bpy.data.objects.new("pv_floor", me)
    me.materials.append(flat_material("pv_floor_" + color, color))
    bpy.context.scene.collection.objects.link(ob)
    return ob


def aim(cam_obj, pos, target, lens=None):
    cam_obj.location = Vector(pos)
    cam_obj.rotation_euler = (Vector(target) - Vector(pos)).to_track_quat("-Z", "Y").to_euler()
    if lens:
        cam_obj.data.lens = lens


def frame(cam_obj, lo, hi, direction, lens=70.0, margin=1.08):
    c = (Vector(lo) + Vector(hi)) / 2
    rad = (Vector(hi) - Vector(lo)).length / 2
    fov = 2 * atan(18.0 / lens)
    dist = rad / sin(fov / 2) * margin
    d = Vector(direction).normalized()
    cam_obj.data.clip_start = max(0.01, dist * 0.02)
    cam_obj.data.clip_end = dist * 20 + 1000
    aim(cam_obj, c + d * dist, c, lens)


def world_bounds(objs):
    lo = Vector((1e18,) * 3)
    hi = Vector((-1e18,) * 3)
    for o in objs:
        if o.type != "MESH":
            continue
        for v in o.data.vertices:
            p = o.matrix_world @ v.co
            for k in range(3):
                lo[k] = min(lo[k], p[k])
                hi[k] = max(hi[k], p[k])
    return lo, hi


def render(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def magick(args):
    try:
        subprocess.run(["magick"] + args, check=True, capture_output=True)
        return True
    except Exception as exc:       # ImageMagick missing or failed: previews still exist
        print("WARNING: magick failed:", exc)
        return False


VIEW = {"blocks": (-0.62, -1.0, 0.55), "people": (-0.28, -1.0, 0.22), "slingshot": (-0.35, -1.0, 0.25),
        "rocks": (-0.5, -1.0, 0.5), "env_small": (-0.45, -1.0, 0.38), "env_large": (-0.4, -1.0, 0.22)}


def render_asset(asset_id, root, objs, out_dir, res=800):
    """Render the asset that verify() left imported in the current scene."""
    spec = SPECS[asset_id]
    apply_preview_materials(objs)
    sc, cam = setup_scene((res, res))
    lo, hi = world_bounds(objs)
    floating = asset_id.startswith("cloud") or asset_id == "pouch"
    if not floating:
        add_floor(lo.z)
    direction = VIEW[spec["cat"]]
    if asset_id == "pouch":
        direction = (-0.75, -1.0, 0.45)     # outside of the cradle, as the player sees it
    if asset_id == "platform_cliff":
        direction = (-0.4, -1.0, 0.45)
    frame(cam, lo, hi, direction)
    by_name = {o.name: o for o in objs}
    out = os.path.join(out_dir, asset_id + ".png")
    if spec["cat"] == "people":
        tiles = []
        for face in FACES:
            for f in FACES:
                by_name[f].hide_render = (f != face)
            p = os.path.join(out_dir, "%s__%s.png" % (asset_id, face[5:]))
            render(p)
            tiles.append(p)
        # back three-quarter view with the idle face
        for f in FACES:
            by_name[f].hide_render = (f != "face_idle")
        frame(cam, lo, hi, (0.75, 0.85, 0.3))
        p = os.path.join(out_dir, "%s__back.png" % asset_id)
        render(p)
        tiles.append(p)
        magick(tiles + ["+append", "PNG24:" + out])
    else:
        render(out)
        if asset_id == "slingshot":
            frame(cam, lo, hi, (0.9, -0.5, 0.3))
            render(os.path.join(out_dir, "slingshot__side.png"))
        if asset_id == "pouch":
            frame(cam, lo, hi, (0.55, 1.0, 0.45))
            render(os.path.join(out_dir, "pouch__inside.png"))
    return out


def contact_sheets(out_dir, ids):
    sheets = []
    for cat in CATEGORIES:
        files = [os.path.join(out_dir, i + ".png") for i in ids if SPECS[i]["cat"] == cat]
        files = [f for f in files if os.path.exists(f)]
        if not files:
            continue
        sheet = os.path.join(out_dir, "sheet_%s.png" % cat)
        if cat == "people":
            ok = magick(files + ["-resize", "50%", "-append", "PNG24:" + sheet])
            small = os.path.join(out_dir, "sheet_people_small.png")
            tiles = []
            for i in ids:
                if SPECS[i]["cat"] != "people":
                    continue
                for face in FACES:
                    tiles.append(os.path.join(out_dir, "%s__%s.png" % (i, face[5:])))
            tiles = [t for t in tiles if os.path.exists(t)]
            if tiles:
                magick(["montage"] + tiles + ["-resize", "96x96", "-tile", "3x", "-geometry", "+2+2", "-background",
                                              "#9CCBF2", "PNG24:" + small])
                sheets.append(small)
        else:
            cols = 5 if len(files) > 8 else 4
            ok = magick(["montage", "-label", "%t"] + files + ["-resize", "400x400", "-tile", "%dx" % cols, "-geometry",
                                                               "+4+4", "-background", "#FFFFFF", "-pointsize", "16",
                                                               "PNG24:" + sheet])
        if ok:
            sheets.append(sheet)
    return sheets


# ---------------------------------------------------------------- beauty ----
def _place(models_dir, asset_id, pos, rot_y=0.0, face="face_idle", scale=1.0):
    """pos and rot_y in glTF axes."""
    root, objs = import_glb(os.path.join(models_dir, asset_id + ".glb"))
    root.location = Vector((pos[0], -pos[2], pos[1]))
    root.rotation_euler = (0, 0, radians(rot_y))
    root.scale = (scale, scale, scale)
    for o in objs:
        base = o.name.split(".")[0]
        if base in FACES:
            o.hide_render = (base != face)
    apply_preview_materials(objs)
    return root, objs


def beauty_structure(models_dir, out_png, manifest, res=(1600, 900)):
    reset_scene()
    sc, cam = setup_scene(res, samples=32, sun_dir=(-0.55, -0.45, 0.8), sun_energy=3.8, ambient=0.9)
    add_floor(0.0, 900.0, "#8FD15A")
    rng = random.Random(42)
    P = lambda *a, **k: _place(models_dir, *a, **k)
    seat = manifest.get("pouch", {}).get("meta", {}).get("rock_seat_gltf", [0, 0, -0.2])
    rest = manifest.get("slingshot", {}).get("nodes", {}).get("rest", {}).get("local", [0, 2.92, 0.32])
    P("slingshot", (0, 0, 0))
    P("pouch", rest)
    P("rock_a", (rest[0] + seat[0], rest[1] + seat[1], rest[2] + seat[2]))
    P("rock_b", (1.5, 0.27, 0.9), 20)
    P("rock_c", (2.05, 0.27, 0.5), 70)
    zc = -9.0
    P("block_stone_slab", (0, 0.15, zc))
    P("block_wood_post", (-1.0, 1.1, zc))
    P("block_wood_post", (1.0, 1.1, zc))
    P("villager_king", (0, 0.75, zc))
    P("block_wood_plank_long", (0, 2.0, zc))
    P("block_wood_post_short", (-0.9, 2.5, zc))
    P("block_wood_post_short", (0.9, 2.5, zc))
    P("villager_farmer", (0, 2.55, zc))
    P("block_wood_plank_long", (0, 3.0, zc))
    P("block_wood_roof", (0, 3.5, zc))
    P("block_stone_block", (-2.4, 0.3, zc))
    P("block_stone_block", (-2.4, 0.9, zc))
    P("villager_knight", (-2.4, 1.65, zc), face="face_scared")
    P("block_stone_pillar", (-3.65, 0.8, zc))
    P("block_wood_plank_short", (-3.65, 1.7, zc))
    P("block_tnt_crate", (2.1, 0.3, zc))
    P("block_wood_cube", (2.7, 0.3, zc))
    P("block_glass_cube", (2.4, 0.9, zc))
    P("villager_jester", (2.4, 1.65, zc))
    P("block_glass_panel", (3.75, 0.8, zc))
    P("block_stone_cube", (4.6, 0.3, zc))
    P("block_stone_cube", (-4.6, 0.3, zc + 0.3), 15)
    # scenery
    P("platform_cliff", (-11, 1.6, -22))
    P("tree_blossom", (-11, 1.6, -22.5))
    P("tree_round", (-7.5, 0, -15))
    P("tree_tall", (8.5, 0, -17))
    P("tree_round", (13, 0, -24), 140, scale=1.15)
    P("tree_tall", (-16, 0, -30), 60)
    P("tree_blossom", (6.2, 0, -12.5), 200)
    P("bush_a", (-5.2, 0, -10.5))
    P("bush_b", (5.6, 0, -10.0), 30)
    P("bush_a", (3.4, 0, -3.5), 120)
    P("boulder_a", (-4.2, 0, -5.5), 30)
    P("boulder_b", (4.9, 0, -6.4), 80)
    P("signpost", (2.6, 0, -2.2), -15)
    P("mushroom", (-1.5, 0, 1.2))
    P("mushroom", (-1.9, 0, 0.7), 90, scale=0.7)
    for i in range(6):
        P("fence_segment", (-11 + 2.0 * i, 0, -12.5 + 0.0))
    P("windmill", (17, 0, -34), -20)
    P("hill_a", (-22, 0, -70), 10)
    P("hill_b", (24, 0, -80), -5)
    P("hill_a", (60, 0, -95), 30)
    P("mountain_far", (-5, 0, -150))
    P("cloud_a", (-18, 17, -70))
    P("cloud_b", (14, 24, -90))
    P("cloud_c", (40, 16, -80))
    P("cloud_a", (-45, 26, -110), 0, scale=1.5)
    for i in range(46):
        x, z = rng.uniform(-7, 7), rng.uniform(-7.5, 3.5)
        if abs(x) < 1.1 and abs(z) < 1.1:
            continue
        P(rng.choice(["grass_tuft", "grass_tuft", "grass_tuft", "flower_a", "flower_b"]), (x, 0, z),
          rng.uniform(0, 360), scale=rng.uniform(0.9, 1.4))
    cam.data.clip_start, cam.data.clip_end = 0.1, 2000
    aim(cam, (3.1, -8.4, 2.9), (-0.4, 5.0, 1.9), 32)
    render(out_png)
    # second angle: closer on the structure
    aim(cam, (2.2, 2.6, 2.4), (-0.1, 9.0, 1.7), 40)
    render(out_png.replace(".png", "_close.png"))


def beauty_lineup(models_dir, out_png, res=(1600, 900)):
    reset_scene()
    sc, cam = setup_scene(res, samples=32, sun_dir=(-0.5, -0.7, 0.8), sun_energy=3.6, ambient=0.9)
    add_floor(0.0, 300.0, "#8FD15A")
    P = lambda *a, **k: _place(models_dir, *a, **k)
    P("block_wood_plank_long", (-1.25, 0.1, 0))
    P("block_wood_plank_long", (1.25, 0.1, 0))
    for k, (v, face) in enumerate((("villager_farmer", "face_idle"), ("villager_knight", "face_scared"),
                                   ("villager_king", "face_idle"), ("villager_jester", "face_ko"))):
        P(v, (-1.35 + 0.9 * k, 0.65, 0), face=face)
    P("rock_a", (-2.25, 0.28, 0.9), 0)
    P("rock_b", (-1.6, 0.28, 1.1), 40)
    P("rock_c", (1.55, 0.28, 1.1), 100)
    P("pouch", (2.2, 0.3, 0.95), 160)
    P("block_tnt_crate", (2.35, 0.5, 0.0), 0)
    P("block_stone_cube", (-2.35, 0.5, 0.0), 0)
    P("grass_tuft", (0.9, 0, 1.2))
    P("flower_a", (-0.9, 0, 1.2))
    P("mushroom", (0.2, 0, 1.3))
    P("bush_a", (-2.6, 0, -1.6))
    P("tree_round", (2.5, 0, -5.5))
    cam.data.clip_start, cam.data.clip_end = 0.05, 500
    aim(cam, (0.5, -4.9, 1.45), (0.0, 0.0, 0.60), 50)
    render(out_png)


def vertex_color_sheet(models_dir, out_png, res=(1800, 700)):
    """Baked vertex colours only (what the engine multiplies over base colour)."""
    reset_scene()
    sc, cam = setup_scene(res, samples=8, sky="#808080", ambient=0.0, sun_energy=0.0)
    m = bpy.data.materials.new("pv_vc_only")
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    vc = nt.nodes.new("ShaderNodeVertexColor")
    nt.links.new(vc.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    x = 0.0
    for asset_id, face, sc_ in (("block_wood_post", None, 1.6), ("block_tnt_crate", None, 2.2),
                                ("villager_farmer", "face_idle", 2.6), ("villager_king", "face_scared", 2.6),
                                ("slingshot", None, 1.0), ("mushroom", None, 3.0), ("tree_round", None, 0.62),
                                ("platform_cliff", None, 0.42), ("cloud_a", None, 0.45), ("windmill", None, 0.36)):
        root, objs = import_glb(os.path.join(models_dir, asset_id + ".glb"))
        lo, hi = world_bounds(objs)
        w = (hi.x - lo.x) * sc_
        root.scale = (sc_, sc_, sc_)
        root.location = (x + w / 2 - (lo.x + hi.x) / 2 * sc_, 0, -lo.z * sc_)
        x += w + 0.5
        for o in objs:
            base = o.name.split(".")[0]
            if base in FACES:
                o.hide_render = (base != face)
            if o.type == "MESH":
                for slot in o.material_slots:
                    slot.material = m
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = x + 0.5
    cam.data.clip_end = 500
    aim(cam, (x / 2 - 0.25 - 12, -40, 16), (x / 2 - 0.25, 0, 1.6))
    render(out_png)
