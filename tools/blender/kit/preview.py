"""Headless EEVEE previews rendered from the exported GLBs (so what you see is
what the engine gets: names, vertex colours, normals)."""
import os
import random
import subprocess
from math import radians, atan, sin

import bpy
from mathutils import Vector

from .common import PALETTE, hex_to_linear, reset_scene
from .contract import SPECS, CATEGORIES
from .verify import import_glb

SKY_COLOR = "#9CCBF2"
FLOOR_COLOR = "#B9C4D0"
MEADOW_COLOR = "#8FD15A"
FACE_NODE_NAMES = ("face_idle", "face_scared", "face_ko")     # a villager shows one of these at a time
HALF_SENSOR_WIDTH_MM = 18.0     # Blender's default camera sensor is 36 mm wide


def _expression_name(face_node_name):
    """"face_idle" -> "idle"."""
    return face_node_name[len("face_"):]


def _socket(sockets, identifier):
    """The node socket with this identifier (several sockets of a Mix node share one display name)."""
    for socket in sockets:
        if socket.identifier == identifier:
            return socket
    raise KeyError(identifier)


def preview_material(name):
    """Palette colour multiplied by the baked vertex colour."""
    palette_name = name.split(".")[0]
    preview_name = "pv_" + palette_name
    material = bpy.data.materials.get(preview_name)
    if material is not None:
        return material
    hex_color, roughness, metallic = PALETTE[palette_name]
    linear = hex_to_linear(hex_color)
    material = bpy.data.materials.new(preview_name)
    tree = material.node_tree
    for node in list(tree.nodes):
        tree.nodes.remove(node)
    output = tree.nodes.new("ShaderNodeOutputMaterial")
    bsdf = tree.nodes.new("ShaderNodeBsdfPrincipled")
    vertex_color = tree.nodes.new("ShaderNodeVertexColor")
    mix = tree.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    _socket(mix.inputs, "Factor_Float").default_value = 1.0
    _socket(mix.inputs, "A_Color").default_value = (linear[0], linear[1], linear[2], 1.0)
    tree.links.new(vertex_color.outputs["Color"], _socket(mix.inputs, "B_Color"))
    tree.links.new(_socket(mix.outputs, "Result_Color"), bsdf.inputs["Base Color"])
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic * 0.6
    tree.links.new(bsdf.outputs["BSDF"], output.inputs["Surface"])
    material.use_backface_culling = True
    return material


def flat_material(name, hex_color, roughness=0.9):
    """A material of one plain colour, made once and then reused by name."""
    material = bpy.data.materials.get(name)
    if material is not None:
        return material
    linear = hex_to_linear(hex_color)
    material = bpy.data.materials.new(name)
    for node in material.node_tree.nodes:
        if node.bl_idname == "ShaderNodeBsdfPrincipled":
            node.inputs["Base Color"].default_value = (linear[0], linear[1], linear[2], 1.0)
            node.inputs["Roughness"].default_value = roughness
    return material


def apply_preview_materials(objects):
    """Swap every imported material for its preview material (their names start with "pv_")."""
    for obj in objects:
        if obj.type != "MESH":
            continue
        for slot in obj.material_slots:
            if slot.material is not None and not slot.material.name.startswith("pv_"):
                slot.material = preview_material(slot.material.name)


def setup_scene(resolution=(800, 800), samples=24, sky_color=SKY_COLOR, sun_direction=(-0.45, -0.62, 0.85),
                sun_energy=3.0, ambient_strength=0.7):
    """Render settings, a sky coloured world, a sun and a camera in the current scene.

    sun_direction points from the scene toward the sun. Returns (scene, camera object)."""
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x, scene.render.resolution_y = resolution
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.view_settings.view_transform = "Standard"
    try:
        scene.eevee.taa_render_samples = samples
        scene.eevee.use_shadows = True
    except Exception:
        pass
    world = bpy.data.worlds.new("pv_world")
    scene.world = world
    background = None
    if world.node_tree is not None:
        for node in world.node_tree.nodes:
            if node.type == "BACKGROUND":
                background = node
    linear = hex_to_linear(sky_color)
    if background is not None:
        background.inputs[0].default_value = (linear[0], linear[1], linear[2], 1.0)
        background.inputs[1].default_value = ambient_strength
    world.color = linear
    sun = bpy.data.lights.new("pv_sun", "SUN")
    sun.energy = sun_energy
    sun.angle = radians(6)
    sun_object = bpy.data.objects.new("pv_sun", sun)
    scene.collection.objects.link(sun_object)
    sun_object.rotation_euler = (-Vector(sun_direction)).to_track_quat("-Z", "Y").to_euler()
    camera_data = bpy.data.cameras.new("pv_cam")
    camera = bpy.data.objects.new("pv_cam", camera_data)
    scene.collection.objects.link(camera)
    scene.camera = camera
    return scene, camera


def add_floor(z, half_size=400.0, color=FLOOR_COLOR):
    mesh = bpy.data.meshes.new("pv_floor")
    corners = [(-half_size, -half_size, z), (half_size, -half_size, z), (half_size, half_size, z),
               (-half_size, half_size, z)]
    mesh.from_pydata(corners, [], [(0, 1, 2, 3)])
    floor = bpy.data.objects.new("pv_floor", mesh)
    mesh.materials.append(flat_material("pv_floor_" + color, color))
    bpy.context.scene.collection.objects.link(floor)
    return floor


def aim_camera(camera, position, target, lens=None):
    """Put the camera at position, looking at target. lens: focal length in mm."""
    camera.location = Vector(position)
    camera.rotation_euler = (Vector(target) - Vector(position)).to_track_quat("-Z", "Y").to_euler()
    if lens:
        camera.data.lens = lens


def frame_camera(camera, lowest, highest, direction, lens=70.0, margin=1.08):
    """Look at the bounding box (lowest, highest) from the side direction points to, from just far enough
    away for all of it to be in view."""
    center = (Vector(lowest) + Vector(highest)) / 2
    radius = (Vector(highest) - Vector(lowest)).length / 2
    field_of_view = 2 * atan(HALF_SENSOR_WIDTH_MM / lens)
    distance = radius / sin(field_of_view / 2) * margin
    view_direction = Vector(direction).normalized()
    camera.data.clip_start = max(0.01, distance * 0.02)
    camera.data.clip_end = distance * 20 + 1000
    aim_camera(camera, center + view_direction * distance, center, lens)


def world_bounds(objects):
    """(lowest corner, highest corner) of all the meshes together, in world space."""
    lowest = Vector((1e18,) * 3)
    highest = Vector((-1e18,) * 3)
    for obj in objects:
        if obj.type != "MESH":
            continue
        for vert in obj.data.vertices:
            point = obj.matrix_world @ vert.co
            for axis in range(3):
                lowest[axis] = min(lowest[axis], point[axis])
                highest[axis] = max(highest[axis], point[axis])
    return lowest, highest


def render_to(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def run_magick(args):
    """Run ImageMagick. Returns whether it worked."""
    try:
        subprocess.run(["magick"] + args, check=True, capture_output=True)
        return True
    except Exception as exc:       # ImageMagick missing or failed: previews still exist
        print("WARNING: magick failed:", exc)
        return False


# From where the camera looks at an asset of each category (Blender axes: the front of an asset is -Y).
VIEW_DIRECTIONS = {"blocks": (-0.62, -1.0, 0.55), "people": (-0.28, -1.0, 0.22), "slingshot": (-0.35, -1.0, 0.25),
                   "rocks": (-0.5, -1.0, 0.5), "env_small": (-0.45, -1.0, 0.38), "env_large": (-0.4, -1.0, 0.22)}


def render_asset(asset_id, root, objects, out_dir, resolution=800):
    """Render the asset that verify() left imported in the current scene."""
    spec = SPECS[asset_id]
    apply_preview_materials(objects)
    scene, camera = setup_scene((resolution, resolution))
    lowest, highest = world_bounds(objects)
    is_floating = asset_id.startswith("cloud") or asset_id == "pouch"
    if not is_floating:
        add_floor(lowest.z)
    direction = VIEW_DIRECTIONS[spec["category"]]
    if asset_id == "pouch":
        direction = (-0.75, -1.0, 0.45)     # outside of the cradle, as the player sees it
    if asset_id == "platform_cliff":
        direction = (-0.4, -1.0, 0.45)
    frame_camera(camera, lowest, highest, direction)
    objects_by_name = {obj.name: obj for obj in objects}
    sheet_path = os.path.join(out_dir, asset_id + ".png")
    if spec["category"] == "people":
        # one tile per face, then one from behind, joined side by side
        tiles = []
        for face in FACE_NODE_NAMES:
            for other_face in FACE_NODE_NAMES:
                objects_by_name[other_face].hide_render = (other_face != face)
            tile_path = os.path.join(out_dir, "%s__%s.png" % (asset_id, _expression_name(face)))
            render_to(tile_path)
            tiles.append(tile_path)
        # back three-quarter view with the idle face
        for other_face in FACE_NODE_NAMES:
            objects_by_name[other_face].hide_render = (other_face != "face_idle")
        frame_camera(camera, lowest, highest, (0.75, 0.85, 0.3))
        tile_path = os.path.join(out_dir, "%s__back.png" % asset_id)
        render_to(tile_path)
        tiles.append(tile_path)
        run_magick(tiles + ["+append", "PNG24:" + sheet_path])
    else:
        render_to(sheet_path)
        if asset_id == "slingshot":
            frame_camera(camera, lowest, highest, (0.9, -0.5, 0.3))
            render_to(os.path.join(out_dir, "slingshot__side.png"))
        if asset_id == "pouch":
            frame_camera(camera, lowest, highest, (0.55, 1.0, 0.45))
            render_to(os.path.join(out_dir, "pouch__inside.png"))
    return sheet_path


def contact_sheets(out_dir, ids):
    """Join the previews of each category into one overview image. Returns the paths of the sheets."""
    sheets = []
    for category in CATEGORIES:
        files = [os.path.join(out_dir, asset_id + ".png") for asset_id in ids
                 if SPECS[asset_id]["category"] == category]
        files = [path for path in files if os.path.exists(path)]
        if not files:
            continue
        sheet = os.path.join(out_dir, "sheet_%s.png" % category)
        if category == "people":
            ok = run_magick(files + ["-resize", "50%", "-append", "PNG24:" + sheet])
            # and a second, small sheet: just the three faces of every villager
            small = os.path.join(out_dir, "sheet_people_small.png")
            tiles = []
            for asset_id in ids:
                if SPECS[asset_id]["category"] != "people":
                    continue
                for face in FACE_NODE_NAMES:
                    tiles.append(os.path.join(out_dir, "%s__%s.png" % (asset_id, _expression_name(face))))
            tiles = [tile for tile in tiles if os.path.exists(tile)]
            if tiles:
                run_magick(["montage"] + tiles + ["-resize", "96x96", "-tile", "3x", "-geometry", "+2+2", "-background",
                                                  SKY_COLOR, "PNG24:" + small])
                sheets.append(small)
        else:
            columns = 5 if len(files) > 8 else 4
            ok = run_magick(["montage", "-label", "%t"] + files
                            + ["-resize", "400x400", "-tile", "%dx" % columns, "-geometry", "+4+4",
                               "-background", "#FFFFFF", "-pointsize", "16", "PNG24:" + sheet])
        if ok:
            sheets.append(sheet)
    return sheets


# ---------------------------------------------------------------- beauty ----
def _place_asset(models_dir, asset_id, position, rotation_y_degrees=0.0, face="face_idle", scale=1.0):
    """Import an asset into the scene. position and rotation_y_degrees are in glTF axes (Y up).

    face: which face a villager shows."""
    root, objects = import_glb(os.path.join(models_dir, asset_id + ".glb"))
    root.location = Vector((position[0], -position[2], position[1]))
    root.rotation_euler = (0, 0, radians(rotation_y_degrees))
    root.scale = (scale, scale, scale)
    for obj in objects:
        node_name = obj.name.split(".")[0]
        if node_name in FACE_NODE_NAMES:
            obj.hide_render = (node_name != face)
    apply_preview_materials(objects)
    return root, objects


def beauty_structure(models_dir, out_png, manifest_assets, resolution=(1600, 900)):
    """A whole scene as the game might show it: the loaded slingshot in front, a structure with villagers
    behind it and scenery all around. Renders out_png and a closer view next to it.

    manifest_assets: the "assets" part of the manifest, for where the pouch rests and where the rock sits in it."""
    reset_scene()
    scene, camera = setup_scene(resolution, samples=32, sun_direction=(-0.55, -0.45, 0.8), sun_energy=3.8,
                                ambient_strength=0.9)
    add_floor(0.0, 900.0, MEADOW_COLOR)
    rng = random.Random(42)

    def place(*args, **options):
        return _place_asset(models_dir, *args, **options)

    rock_seat = manifest_assets.get("pouch", {}).get("meta", {}).get("rock_seat_gltf", [0, 0, -0.2])
    rest_position = manifest_assets.get("slingshot", {}).get("nodes", {}).get("rest", {}).get("local", [0, 2.92, 0.32])
    # the slingshot with a rock in its pouch, and two more rocks beside it
    place("slingshot", (0, 0, 0))
    place("pouch", rest_position)
    place("rock_a", (rest_position[0] + rock_seat[0], rest_position[1] + rock_seat[1], rest_position[2] + rock_seat[2]))
    place("rock_b", (1.5, 0.27, 0.9), 20)
    place("rock_c", (2.05, 0.27, 0.5), 70)
    # the structure to knock down
    structure_z = -9.0
    place("block_stone_slab", (0, 0.15, structure_z))
    place("block_wood_post", (-1.0, 1.1, structure_z))
    place("block_wood_post", (1.0, 1.1, structure_z))
    place("villager_king", (0, 0.75, structure_z))
    place("block_wood_plank_long", (0, 2.0, structure_z))
    place("block_wood_post_short", (-0.9, 2.5, structure_z))
    place("block_wood_post_short", (0.9, 2.5, structure_z))
    place("villager_farmer", (0, 2.55, structure_z))
    place("block_wood_plank_long", (0, 3.0, structure_z))
    place("block_wood_roof", (0, 3.5, structure_z))
    place("block_stone_block", (-2.4, 0.3, structure_z))
    place("block_stone_block", (-2.4, 0.9, structure_z))
    place("villager_knight", (-2.4, 1.65, structure_z), face="face_scared")
    place("block_stone_pillar", (-3.65, 0.8, structure_z))
    place("block_wood_plank_short", (-3.65, 1.7, structure_z))
    place("block_tnt_crate", (2.1, 0.3, structure_z))
    place("block_wood_cube", (2.7, 0.3, structure_z))
    place("block_glass_cube", (2.4, 0.9, structure_z))
    place("villager_jester", (2.4, 1.65, structure_z))
    place("block_glass_panel", (3.75, 0.8, structure_z))
    place("block_stone_cube", (4.6, 0.3, structure_z))
    place("block_stone_cube", (-4.6, 0.3, structure_z + 0.3), 15)
    # scenery
    place("platform_cliff", (-11, 1.6, -22))
    place("tree_blossom", (-11, 1.6, -22.5))
    place("tree_round", (-7.5, 0, -15))
    place("tree_tall", (8.5, 0, -17))
    place("tree_round", (13, 0, -24), 140, scale=1.15)
    place("tree_tall", (-16, 0, -30), 60)
    place("tree_blossom", (6.2, 0, -12.5), 200)
    place("bush_a", (-5.2, 0, -10.5))
    place("bush_b", (5.6, 0, -10.0), 30)
    place("bush_a", (3.4, 0, -3.5), 120)
    place("boulder_a", (-4.2, 0, -5.5), 30)
    place("boulder_b", (4.9, 0, -6.4), 80)
    place("signpost", (2.6, 0, -2.2), -15)
    place("mushroom", (-1.5, 0, 1.2))
    place("mushroom", (-1.9, 0, 0.7), 90, scale=0.7)
    for i in range(6):
        place("fence_segment", (-11 + 2.0 * i, 0, -12.5 + 0.0))
    place("windmill", (17, 0, -34), -20)
    place("hill_a", (-22, 0, -70), 10)
    place("hill_b", (24, 0, -80), -5)
    place("hill_a", (60, 0, -95), 30)
    place("mountain_far", (-5, 0, -150))
    place("cloud_a", (-18, 17, -70))
    place("cloud_b", (14, 24, -90))
    place("cloud_c", (40, 16, -80))
    place("cloud_a", (-45, 26, -110), 0, scale=1.5)
    # grass and flowers scattered over the foreground, but not on the slingshot's mound
    for i in range(46):
        x, z = rng.uniform(-7, 7), rng.uniform(-7.5, 3.5)
        if abs(x) < 1.1 and abs(z) < 1.1:
            continue
        place(rng.choice(["grass_tuft", "grass_tuft", "grass_tuft", "flower_a", "flower_b"]), (x, 0, z),
              rng.uniform(0, 360), scale=rng.uniform(0.9, 1.4))
    camera.data.clip_start, camera.data.clip_end = 0.1, 2000
    aim_camera(camera, (3.1, -8.4, 2.9), (-0.4, 5.0, 1.9), 32)
    render_to(out_png)
    # second angle: closer on the structure
    aim_camera(camera, (2.2, 2.6, 2.4), (-0.1, 9.0, 1.7), 40)
    render_to(out_png.replace(".png", "_close.png"))


def beauty_lineup(models_dir, out_png, resolution=(1600, 900)):
    """The four villagers side by side on two planks, with a few small props, seen from close up."""
    reset_scene()
    scene, camera = setup_scene(resolution, samples=32, sun_direction=(-0.5, -0.7, 0.8), sun_energy=3.6,
                                ambient_strength=0.9)
    add_floor(0.0, 300.0, MEADOW_COLOR)

    def place(*args, **options):
        return _place_asset(models_dir, *args, **options)

    place("block_wood_plank_long", (-1.25, 0.1, 0))
    place("block_wood_plank_long", (1.25, 0.1, 0))
    for index, (villager_id, face) in enumerate((("villager_farmer", "face_idle"), ("villager_knight", "face_scared"),
                                                 ("villager_king", "face_idle"), ("villager_jester", "face_ko"))):
        place(villager_id, (-1.35 + 0.9 * index, 0.65, 0), face=face)
    place("rock_a", (-2.25, 0.28, 0.9), 0)
    place("rock_b", (-1.6, 0.28, 1.1), 40)
    place("rock_c", (1.55, 0.28, 1.1), 100)
    place("pouch", (2.2, 0.3, 0.95), 160)
    place("block_tnt_crate", (2.35, 0.5, 0.0), 0)
    place("block_stone_cube", (-2.35, 0.5, 0.0), 0)
    place("grass_tuft", (0.9, 0, 1.2))
    place("flower_a", (-0.9, 0, 1.2))
    place("mushroom", (0.2, 0, 1.3))
    place("bush_a", (-2.6, 0, -1.6))
    place("tree_round", (2.5, 0, -5.5))
    camera.data.clip_start, camera.data.clip_end = 0.05, 500
    aim_camera(camera, (0.5, -4.9, 1.45), (0.0, 0.0, 0.60), 50)
    render_to(out_png)


def vertex_color_sheet(models_dir, out_png, resolution=(1800, 700)):
    """Baked vertex colours only (what the engine multiplies over base colour)."""
    reset_scene()
    scene, camera = setup_scene(resolution, samples=8, sky_color="#808080", ambient_strength=0.0, sun_energy=0.0)
    material = bpy.data.materials.new("pv_vc_only")
    tree = material.node_tree
    for node in list(tree.nodes):
        tree.nodes.remove(node)
    output = tree.nodes.new("ShaderNodeOutputMaterial")
    emission = tree.nodes.new("ShaderNodeEmission")
    vertex_color = tree.nodes.new("ShaderNodeVertexColor")
    tree.links.new(vertex_color.outputs["Color"], emission.inputs["Color"])
    tree.links.new(emission.outputs["Emission"], output.inputs["Surface"])
    # (asset, face to show, scale that makes it about as big as the others), lined up along X
    next_x = 0.0
    for asset_id, face, scale in (("block_wood_post", None, 1.6), ("block_tnt_crate", None, 2.2),
                                  ("villager_farmer", "face_idle", 2.6), ("villager_king", "face_scared", 2.6),
                                  ("slingshot", None, 1.0), ("mushroom", None, 3.0), ("tree_round", None, 0.62),
                                  ("platform_cliff", None, 0.42), ("cloud_a", None, 0.45), ("windmill", None, 0.36)):
        root, objects = import_glb(os.path.join(models_dir, asset_id + ".glb"))
        lowest, highest = world_bounds(objects)
        width = (highest.x - lowest.x) * scale
        root.scale = (scale, scale, scale)
        root.location = (next_x + width / 2 - (lowest.x + highest.x) / 2 * scale, 0, -lowest.z * scale)
        next_x += width + 0.5
        for obj in objects:
            node_name = obj.name.split(".")[0]
            if node_name in FACE_NODE_NAMES:
                obj.hide_render = (node_name != face)
            if obj.type == "MESH":
                for slot in obj.material_slots:
                    slot.material = material
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = next_x + 0.5
    camera.data.clip_end = 500
    aim_camera(camera, (next_x / 2 - 0.25 - 12, -40, 16), (next_x / 2 - 0.25, 0, 1.6))
    render_to(out_png)
