"""Blender background script: render labelled, private reference crops (not replay evidence)."""
import math
import sys
import os
from pathlib import Path

import bpy
import numpy as np
if "bool" not in np.__dict__:  # Blender 3.4 glTF importer with NumPy 1.24
    np.bool = np.bool_
from mathutils import Vector


def render(path, out):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(path))
    scene = bpy.context.scene
    idle = next((a for a in bpy.data.actions if 'idle' in a.name.lower() and 'to' not in a.name.lower()), None)
    for obj in scene.objects:
        if obj.type == 'ARMATURE' and idle:
            anim = obj.animation_data_create()
            anim.use_nla = False
            anim.action = idle
    scene.frame_set(int(idle.frame_range[0]) if idle else 1)
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = 1
    scene.cycles.use_denoising = False
    scene.view_layers[0].cycles.use_denoising = False
    scene.render.resolution_x = scene.render.resolution_y = 96
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = True
    scene.view_settings.view_transform = 'Standard'
    # Flat diffuse texture avoids learning lighting that only exists in Blender.
    for mat in bpy.data.materials:
        if not mat.use_nodes: continue
        nodes = mat.node_tree.nodes
        tex = next((n for n in nodes if n.type == 'TEX_IMAGE' and n.image), None)
        dest = next((n for n in nodes if n.type == 'OUTPUT_MATERIAL'), None)
        if tex and dest:
            em = nodes.new('ShaderNodeEmission')
            mat.node_tree.links.new(tex.outputs['Color'], em.inputs['Color'])
            mat.node_tree.links.new(em.outputs[0], dest.inputs['Surface'])
    dg = bpy.context.evaluated_depsgraph_get()
    points = [o.matrix_world @ Vector(p) for ob in scene.objects if ob.type == 'MESH'
              for o in [ob.evaluated_get(dg)] for p in o.bound_box]
    lo = Vector([min(p[i] for p in points) for i in range(3)])
    hi = Vector([max(p[i] for p in points) for i in range(3)])
    center = (lo + hi) * .5
    bpy.ops.object.camera_add()
    camera = bpy.context.object
    scene.camera = camera
    camera.data.type = 'ORTHO'
    for i in range(int(os.environ.get("VIEW_START", 0)), int(os.environ.get("VIEW_END", 4))):
        angle = math.radians(20 + (i % 4)*90 + (i//4)*29)
        axis = Vector((math.sin(angle), math.cos(angle), (.85, .64, 1.05)[i//4])).normalized()
        camera.location = center + axis * (hi-lo).length * 2
        camera.rotation_euler = (-axis).to_track_quat('-Z', 'Y').to_euler()
        camera.data.clip_end = max(1000, (hi-lo).length*5)
        camera.data.clip_start = .0001
        rot = camera.rotation_euler.to_matrix().inverted()
        coords = [rot @ (p-center) for p in points]
        camera.data.ortho_scale = max(abs(p[d]) for p in coords for d in (0,1))*2.1
        scene.render.filepath = str(out/f'{path.stem}-{i}.png')
        bpy.ops.render.render(write_still=True)
        # Invisible helper geometry can dominate bounds (notably Graves). Reframe
        # on rendered alpha rather than enlarging a handful of pixels afterward.
        image = bpy.data.images.load(scene.render.filepath, check_existing=False)
        rgba = np.empty(len(image.pixels), dtype=np.float32)
        image.pixels.foreach_get(rgba)
        yy, xx = np.where(rgba.reshape(96, 96, 4)[:, :, 3] > .5)
        bpy.data.images.remove(image)
        if not len(xx): raise ValueError(f'Empty render: {path}, view {i}')
        span = max(np.ptp(xx)+1, np.ptp(yy)+1)
        if span < 50:
            size = camera.data.ortho_scale
            offset = Vector((((xx.min()+xx.max()+1)/2-48)*size/96,
                             ((yy.min()+yy.max()+1)/2-48)*size/96, 0))
            camera.location += camera.rotation_euler.to_matrix() @ offset
            camera.data.ortho_scale = size * span / 76
            bpy.ops.render.render(write_still=True)


if __name__ == '__main__':
    args = sys.argv[sys.argv.index('--')+1:]
    for name in args[1:]: render(Path(name).resolve(), Path(args[0]).resolve())
