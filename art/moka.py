"""Soft 3D moka, rendered as a seamless transparent loop.
blender -b -P art/moka.py -- <out dir> [frame ...]     no frames = whole loop plus rest.png
"""
import bpy, math, sys
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
OUT, ONLY = args[0], [int(a) for a in args[1:]]
N = 48  # 2 s at 24 fps
TAU = math.tau

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene


def mat(name, color, rough=0.35, metal=0.0, coat=0.0, emit=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Alpha"].default_value = alpha
    if emit:
        b.inputs["Emission Color"].default_value = (*color, 1)
        b.inputs["Emission Strength"].default_value = emit
    return m


STEEL = mat("steel", (0.90, 0.89, 0.91), 0.26, 0.55, 0.5)
COFFEE = mat("coffee", (0.10, 0.032, 0.012), 0.15, 0, 0.8)
BAND = mat("band", (0.46, 0.45, 0.47), 0.3, 0.8)
BLACK = mat("bakelite", (0.035, 0.025, 0.03), 0.3, 0, 0.6)
STEAM = mat("steam", (1, 0.97, 0.94), 0.9, emit=0.25)
FLAME = mat("flame", (1.0, 0.16, 0.015), 0.5, emit=0.75)
CORE = mat("core", (1.0, 0.60, 0.08), 0.5, emit=1.0)
BRASS = mat("valve", (0.9, 0.55, 0.16), 0.25, 0.9)

root = bpy.data.objects.new("root", None)
sc.collection.objects.link(root)


def finish(o, m, parent=root, bevel=0.06, smooth=True):
    o.data.materials.append(m)
    o.parent = parent
    if bevel:
        b = o.modifiers.new("bevel", "BEVEL")
        b.width, b.segments, b.limit_method, b.angle_limit = bevel, 5, "ANGLE", math.radians(20)
        o.modifiers.new("wn", "WEIGHTED_NORMAL").keep_sharp = False
    if smooth:
        for p in o.data.polygons:
            p.use_smooth = True
    return o


def octo(name, rings, m, parent=root, bevel=0.06, offset=(0, 0, 0)):
    """Eight sided solid from (z, radius) rings."""
    v, f = [], []
    for z, r in rings:
        v += [(r * math.cos(TAU * (i + .5) / 8), r * math.sin(TAU * (i + .5) / 8), z) for i in range(8)]
    for k in range(len(rings) - 1):
        f += [(8 * k + i, 8 * k + (i + 1) % 8, 8 * k + 8 + (i + 1) % 8, 8 * k + 8 + i) for i in range(8)]
    f += [tuple(reversed(range(8))), tuple(range(8 * len(rings) - 8, 8 * len(rings)))]
    me = bpy.data.meshes.new(name)
    me.from_pydata(v, [], f)
    o = bpy.data.objects.new(name, me)
    o.location = offset
    sc.collection.objects.link(o)
    return finish(o, m, parent, bevel)


octo("base", [(0.0, 1.02), (0.14, 1.06), (1.28, 0.80)], STEEL)
octo("band", [(1.25, 0.83), (1.47, 0.83)], BAND, bevel=0.05)
top = octo("top", [(1.45, 0.74), (2.72, 1.04)], STEEL)
for i in (3, 4):  # the two left corners of the rim stretch into the spout
    v = top.data.vertices[8 + i]
    v.co.x -= 0.42
    v.co.y *= 0.42

octo("coffee", [(0, 0.90), (0.012, 0.90)], COFFEE, bevel=0, offset=(-0.03, 0, 2.722))

# Stove burner, stays still under the pot
bpy.ops.mesh.primitive_cylinder_add(vertices=64, radius=1.30, depth=0.22, location=(0, 0, -0.13))
finish(bpy.context.object, BLACK, None, 0.08)

# Lid hinges on the handle side (+x)
hinge = bpy.data.objects.new("hinge", None)
hinge.location = (0.98, 0, 2.76)
hinge.parent = root
sc.collection.objects.link(hinge)
octo("lid", [(0, 1.05), (0.10, 1.05), (0.42, 0.30)], STEEL, hinge, 0.05, (-0.98, 0, 0))
bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, radius=0.19, location=(-0.98, 0, 0.60))
bpy.context.object.scale.z = 1.1
finish(bpy.context.object, BLACK, hinge, 0)

bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=0.10, location=(-0.10, -0.89, 0.72))
finish(bpy.context.object, BRASS, root, 0)

# Chunky handle
cu = bpy.data.curves.new("handle", "CURVE")
cu.dimensions, cu.bevel_depth, cu.bevel_resolution, cu.use_fill_caps = "3D", 0.17, 8, True
sp = cu.splines.new("BEZIER")
pts = [(0.92, 0, 2.48), (1.62, 0, 2.50), (1.72, 0, 2.22), (1.56, 0, 1.28)]
sp.bezier_points.add(len(pts) - 1)
for p, c in zip(sp.bezier_points, pts):
    p.co = c
    p.handle_left_type = p.handle_right_type = "AUTO"
h = bpy.data.objects.new("handle", cu)
h.parent = root
cu.materials.append(BLACK)
sc.collection.objects.link(h)
bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=0.17, location=pts[-1])
finish(bpy.context.object, BLACK, root, 0)


def ball(name, m):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=16, radius=1)
    o = bpy.context.object
    o.name = name
    for p in o.data.polygons:
        p.use_smooth = True
    o.data.materials.append(m)
    return o


puffs = [ball(f"puff{i}", STEAM) for i in range(6)]
flames = []
for i in range(9):
    a = TAU * i / 9 + 0.1
    for m, k in ((FLAME, 1.0), (CORE, 0.58)):
        bpy.ops.mesh.primitive_cone_add(vertices=24, radius1=0.27 * k, radius2=0.01, depth=0.78 * k)
        o = bpy.context.object
        o.modifiers.new("s", "SUBSURF").render_levels = 2
        o.data.materials.append(m)
        for p in o.data.polygons:
            p.use_smooth = True
        flames.append((o, a, i, k))


def pose(f, on=True):
    t = f / N  # every term below has a whole number of cycles, so the loop closes
    for o in puffs + [x[0] for x in flames]:
        o.hide_render = not on
    if not on:
        root.location, root.rotation_euler, root.scale = (0, 0, 0), (0, 0, 0), (1, 1, 1)
        hinge.rotation_euler = (0, 0, 0)
        return
    beat = max(0, math.sin(TAU * 2 * t)) ** 2
    root.location = (0.018 * math.sin(TAU * 8 * t), 0, 0.34 + 0.07 * beat)
    root.rotation_euler = (0, math.radians(2.6 * math.sin(TAU * 2 * t + .6) + 0.7 * math.sin(TAU * 8 * t)), 0)
    root.scale = (1 - .022 * beat, 1 - .022 * beat, 1 + .035 * beat)
    hinge.rotation_euler = (0, math.radians(7 + 17 * beat + 2.5 * math.sin(TAU * 6 * t)), 0)
    for i, o in enumerate(puffs):
        k = (t + i / len(puffs)) % 1
        o.location = (-1.18 - 0.42 * k + 0.16 * math.sin(TAU * (k + i * .37)), -0.1 + 0.1 * math.cos(i * 2.1), 3.25 + 1.15 * k)
        s = 0.30 * math.sin(math.pi * k ** 0.62) ** 0.8 * (1 + 0.22 * math.sin(i * 1.9))
        o.scale = (max(s, 1e-3),) * 3
    for o, a, i, k in flames:
        g = 1 + 0.24 * math.sin(TAU * (3 + i % 3) * t + i * 1.7)
        o.scale = (1, 1, g)
        front = 0 if k == 1 else 0.17  # the bright core sits on the camera side
        o.location = (1.0 * math.cos(a) - .36 * front, 1.0 * math.sin(a) - .93 * front, 0.0 + 0.30 * k * g)


# Camera: gentle three quarter view from above
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
sc.collection.objects.link(cam)
sc.camera = cam
target = Vector((0.0, 0, 1.92))
cam.location = target + Vector((-3.6, -9.4, 4.6))
cam.rotation_euler = (target - cam.location).to_track_quat("-Z", "Y").to_euler()
cam.data.type, cam.data.ortho_scale = "ORTHO", 5.2


def area(loc, size, power, color):
    l = bpy.data.lights.new("l", "AREA")
    l.size, l.energy, l.color = size, power, color
    o = bpy.data.objects.new("l", l)
    o.location = loc
    o.rotation_euler = (Vector((0, 0, 1.6)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    sc.collection.objects.link(o)


area((-5, -5, 7), 4, 560, (1, 0.95, 0.88))
area((6, -3, 3), 3, 130, (1, 0.62, 0.40))
area((1, 6, 6), 5, 420, (0.82, 0.86, 1))
w = bpy.data.worlds.new("w")
sc.world = w
w.use_nodes = True
w.node_tree.nodes["Background"].inputs[0].default_value = (0.95, 0.90, 0.88, 1)
w.node_tree.nodes["Background"].inputs[1].default_value = 0.28

sc.render.engine = "CYCLES"
sc.cycles.samples, sc.cycles.use_denoising = 64, True
try:
    pr = bpy.context.preferences.addons["cycles"].preferences
    pr.compute_device_type = "METAL"
    pr.get_devices()
    for d in pr.devices:
        d.use = True
    sc.cycles.device = "GPU"
except Exception as e:
    print("CPU render:", e)
sc.render.film_transparent = True
sc.view_settings.view_transform = "Standard"
sc.render.image_settings.file_format, sc.render.image_settings.color_mode = "PNG", "RGBA"


def shot(path, size):
    sc.render.resolution_x = sc.render.resolution_y = size
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


for f in ONLY or range(N):
    pose(f)
    shot(f"{OUT}/loop-{f:02d}.png", 600 if ONLY else 240)
pose(0, on=False)
shot(f"{OUT}/rest.png", 600 if ONLY else 240)
if not ONLY:
    shot(f"{OUT}/icon.png", 900)
