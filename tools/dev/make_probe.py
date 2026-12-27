"""Generates assets/models/dev_probe.glb, the asset-pipeline probe.

Run headless from the project root:

  "C:/Program Files (x86)/Steam/steamapps/common/Blender/blender.exe" \
      --background --factory-startup --python tools/dev/make_probe.py -- \
      assets/models/dev_probe.glb

Contents (Blender coordinates: +Z up, -Y is the front view direction):
  ProbeRoot    Empty at the origin, parent of everything below
  ProbeBody    1 m cube centred at (0, 0, 0.5), material ProbeMatWhite,
               vertex colours: magenta at the bottom, cyan at the top
  ProbeNose    cone at (0, -0.9, 0.5) with its tip pointing along -Y,
               material ProbeMatBlue
  ProbeSocket  Empty at (0.4, 0.0, 1.2), rotated +90 degrees about Z
"""

import math
import os
import sys

import bpy


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out_path = os.path.abspath(argv[0] if argv else "assets/models/dev_probe.glb")
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    # --factory-startup leaves a cube, a light and a camera in the scene.
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete()

    root = bpy.data.objects.new("ProbeRoot", None)
    bpy.context.collection.objects.link(root)

    white = make_material("ProbeMatWhite", (0.9, 0.9, 0.9, 1.0), vertex_color="Col")
    blue = make_material("ProbeMatBlue", (0.05, 0.2, 0.9, 1.0))

    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0.0, 0.0, 0.5))
    body = bpy.context.object
    body.name = "ProbeBody"
    body.data.name = "ProbeBodyMesh"
    body.data.materials.append(white)
    paint_by_height(body.data, "Col")
    body.parent = root

    # A cone's axis is +Z; rotating +90 degrees about X lays the tip along -Y.
    bpy.ops.mesh.primitive_cone_add(
        vertices=16,
        radius1=0.3,
        depth=0.8,
        location=(0.0, -0.9, 0.5),
        rotation=(math.radians(90.0), 0.0, 0.0),
    )
    nose = bpy.context.object
    nose.name = "ProbeNose"
    nose.data.name = "ProbeNoseMesh"
    nose.data.materials.append(blue)
    nose.parent = root

    socket = bpy.data.objects.new("ProbeSocket", None)
    socket.empty_display_type = "ARROWS"
    socket.location = (0.4, 0.0, 1.2)
    socket.rotation_euler = (0.0, 0.0, math.radians(90.0))
    bpy.context.collection.objects.link(socket)
    socket.parent = root

    export(out_path)
    print("PROBE_WRITTEN", out_path, os.path.getsize(out_path), "bytes")


def make_material(name, base_color, vertex_color=None):
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    bsdf = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf.inputs["Base Color"].default_value = base_color
    bsdf.inputs["Roughness"].default_value = 0.6
    bsdf.inputs["Metallic"].default_value = 0.0
    if vertex_color:
        # Wiring the attribute into the shader is what makes the exporter's
        # default (MATERIAL) mode write COLOR_0.
        tree = material.node_tree
        attribute = tree.nodes.new("ShaderNodeVertexColor")
        attribute.layer_name = vertex_color
        mix = tree.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.blend_type = "MULTIPLY"
        mix.inputs["Factor"].default_value = 1.0
        mix.inputs["A"].default_value = base_color
        tree.links.new(attribute.outputs["Color"], mix.inputs["B"])
        tree.links.new(mix.outputs["Result"], bsdf.inputs["Base Color"])
    return material


def paint_by_height(mesh, name):
    attribute = mesh.color_attributes.new(name=name, type="BYTE_COLOR", domain="CORNER")
    mesh.color_attributes.active_color = attribute
    mesh.color_attributes.render_color_index = mesh.color_attributes.find(name)
    for loop in mesh.loops:
        top = mesh.vertices[loop.vertex_index].co.z > 0.0
        attribute.data[loop.index].color = (0.0, 1.0, 1.0, 1.0) if top else (1.0, 0.0, 1.0, 1.0)


def export(out_path):
    options = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    wanted = {
        "filepath": out_path,
        "export_format": "GLB",
        "export_yup": True,
        "export_apply": True,
        "export_extras": True,
        "export_cameras": False,
        "export_lights": False,
        "export_animations": False,
        "export_vertex_color": "MATERIAL",
        "use_selection": False,
    }
    kwargs = {key: value for key, value in wanted.items() if key in options}
    skipped = sorted(set(wanted) - set(kwargs))
    print("PROBE_EXPORT_OPTIONS", kwargs, "unsupported:", skipped)
    bpy.ops.export_scene.gltf(**kwargs)


main()
